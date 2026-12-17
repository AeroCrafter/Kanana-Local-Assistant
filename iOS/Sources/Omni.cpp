// Kanana-2-o-1.3B inference for one image / one audio clip.
// Encoder constants and operation order follow Kakao's 5112669c model revision.
#include "Omni.hpp"
#include <Accelerate/Accelerate.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>

using V=std::vector<float>;
namespace {
constexpr int widthHidden=512, qWidth=2048, kvWidth=1024, head=128;
constexpr size_t boundary=211081728, omniSize=477074176;
constexpr float pi=3.141592653589793f;
struct Reader {
    const uint16_t* source=nullptr;
    size_t offset;
    V scratch;
    explicit Reader(const char* path,size_t start):offset(start/2) {
        int fd=open(path,O_RDONLY|O_NOFOLLOW);
        struct stat st{};
        if(fd<0)throw 1;
        if(fstat(fd,&st)!=0 || !S_ISREG(st.st_mode)||st.st_size!=omniSize){close(fd);throw 2;}
        void* p=mmap(nullptr,omniSize,PROT_READ,MAP_PRIVATE,fd,0);
        close(fd);
        if(p==MAP_FAILED)throw 3;
        source=static_cast<const uint16_t*>(p);
    }
    ~Reader(){if(source)munmap((void*)source,omniSize);}
    Reader(const Reader&)=delete;
    void read(float* dest,size_t count){
        if(count>omniSize/2-offset)throw 4;
        for(size_t i=0;i<count;i++){
            uint32_t v=uint32_t(source[offset+i])<<16;
            std::memcpy(dest+i,&v,4);
        }
        offset+=count;
    }
    V take(size_t count){V v(count);read(v.data(),count);return v;}
    const float* matrix(size_t count){
        scratch.resize(count);read(scratch.data(),count);return scratch.data();
    }
};
void mul(const float* x,const float* w,float* y,int n,int in,int out){
    cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,n,out,in,1,x,in,w,in,0,y,out);
}
void bias(V& y,const V& b){
    for(size_t off=0;off<y.size();off+=b.size())
        vDSP_vadd(y.data()+off,1,b.data(),1,y.data()+off,1,b.size());
}
V linear(Reader& r,const V& x,int in,int out,bool biased=false){
    if(x.empty()||x.size()%in)throw 5;
    int n=int(x.size()/in);V y(n*out);
    mul(x.data(),r.matrix(size_t(in)*out),y.data(),n,in,out);
    if(biased)bias(y,r.take(out));
    return y;
}
void residual(V& a,const V& b){
    if(a.size()!=b.size())throw 6;
    vDSP_vadd(a.data(),1,b.data(),1,a.data(),1,a.size());
}
void activate(V& x,bool gelu=false){
    if(gelu){for(auto& f:x)f=.5f*f*(1+std::erf(f*.707106781186548f));return;}
    V tmp(x.size());int n=int(x.size());
    vDSP_vneg(x.data(),1,tmp.data(),1,n);vvexpf(tmp.data(),tmp.data(),&n);
    for(int i=0;i<n;i++)x[i]/=1+tmp[i];
}
void normalize(Reader& r,V& x,int dim,bool center=false){
    V w=r.take(dim),b=center?r.take(dim):V(dim,0);
    for(size_t off=0;off<x.size();off+=dim){
        float *p=x.data()+off,mean=0,sq=0;
        if(center){
            vDSP_meanv(p,1,&mean,dim);
            for(int i=0;i<dim;i++)p[i]-=mean;
        }
        vDSP_svesq(p,1,&sq,dim);
        float inverse=1.f/std::sqrt(sq/dim+1e-6f);
        for(int i=0;i<dim;i++)p[i]=p[i]*inverse*w[i]+b[i];
    }
}
struct Coord{int row,col;};
Coord coords(int t,int gridW){
    int m=t/4;
    return {(m/(gridW/2))*2+((t/2)%2),(m%(gridW/2))*2+t%2};
}
void rotary(V& q,V& k,int n,int gridW,bool full){
    const float amp=full?1.f+.1f*std::log(40.f):1.f;
    const float lo=std::floor(128*std::log(4096/(64*pi))/(2*std::log(10000.f)));
    const float hi=std::ceil(128*std::log(4096/(2*pi))/(2*std::log(10000.f)));
    float freq[64];
    for(int j=0;j<64;j++){
        if(gridW)freq[j]=std::pow(10000.f,-float(j%32)/32);
        else {
            float ramp=full?std::clamp((j-lo)/(hi-lo),0.f,1.f):0;
            freq[j]=std::pow(10000.f,-float(j)/64)*(1-ramp+ramp/40);
        }
    }
    for(int t=0;t<n;t++){
        float c[64],s[64];Coord point=gridW?coords(t,gridW):Coord{t,t};
        for(int j=0;j<64;j++){
            const float angle=(j<32?point.row:point.col)*freq[j];
            c[j]=std::cos(angle)*amp;s[j]=std::sin(angle)*amp;
        }
        for(int h=0;h<24;h++){
            float* row=h<16?q.data()+t*qWidth+h*head:k.data()+t*kvWidth+(h-16)*head;
            for(int j=0;j<64;j++){
                float x=row[j],y=row[j+64];
                row[j]=x*c[j]-y*s[j];row[j+64]=x*s[j]+y*c[j];
            }
        }
    }
}
// Audio has 375-token causal blocks. Vision attends bidirectionally in merge order.
V context(const V& q,const V& k,const V& v,int n,bool photo,bool full){
    V result(n*qWidth),scores(n*n);
    for(int h=0;h<16;h++){
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,n,n,head,1/std::sqrt(float(head)),
                    q.data()+h*head,qWidth,k.data()+(h/2)*head,kvWidth,0,scores.data(),n);
        for(int i=0;i<n;i++){
            float* p=scores.data()+i*n;
            int a=full?0:std::max(0,i-511),b=full?n:std::min(n,i+513);
            if(!photo)b=std::min(b,(i/375+1)*375);
            float hi=*std::max_element(p+a,p+b);
            std::fill(p,p+a,0.f);std::fill(p+b,p+n,0.f);
            for(int j=a;j<b;j++)p[j]-=hi;
            int len=b-a;vvexpf(p+a,p+a,&len);
            float sum=0;vDSP_sve(p+a,1,&sum,len);
            vDSP_vsdiv(p+a,1,&sum,p+a,1,len);
        }
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,n,head,n,1,scores.data(),n,
                    v.data()+(h/2)*head,kvWidth,0,result.data()+h*head,qWidth);
    }
    return result;
}
void encode(Reader& r,V& x,int gridW,const OmniFeatures& media){
    int n=int(x.size()/widthHidden);
    for(int layer=0;layer<18;layer++){
        media.checkpoint();
        bool full=layer==2||layer==4||layer==7||layer==9||layer==12||layer==14||layer==15||layer==17;
        V a=x;normalize(r,a,512);
        {
            V q=linear(r,a,512,2048),k=linear(r,a,512,1024),v=linear(r,a,512,1024);
            normalize(r,q,128);normalize(r,k,128);
            rotary(q,k,n,gridW,full);
            V z=context(q,k,v,n,gridW!=0,full);
            V gate=linear(r,a,512,2048);
            int size=int(gate.size());
            vDSP_vneg(gate.data(),1,gate.data(),1,size);vvexpf(gate.data(),gate.data(),&size);
            for(int i=0;i<size;i++)z[i]/=1+gate[i];
            residual(x,linear(r,z,2048,512));
        }
        a=x;normalize(r,a,512);
        V g=linear(r,a,512,768),u=linear(r,a,512,768);
        activate(g);vDSP_vmul(g.data(),1,u.data(),1,g.data(),1,g.size());
        residual(x,linear(r,g,768,512));
    }
}
void checkFeatures(const V& values){
    if(values.empty() || values.size()%1280 || !std::all_of(values.begin(),values.end(),[](float v){return std::isfinite(v);}))throw 7;
}
}

int OmniFeatures::encodePhoto(const char* path,const uint8_t* rgb,int w,int h){
    checkpoint();
    Reader r(path,0);
    int gw=w/16,gh=h/16,n=gw*gh;
    V patches(n*1536);
    for(int t=0;t<n;t++){
        auto tile=coords(t,gw);
        for(int c=0;c<3;c++)for(int y=0;y<16;y++)for(int x=0;x<16;x++){
            int p=((tile.row*16+y)*w+tile.col*16+x)*3+c;
            auto a=patches.data()+t*1536+c*512+y*16+x;
            a[0]=a[256]=rgb[p]*(2.f/255)-1;
        }
    }
    V hidden=linear(r,patches,1536,512,true);
    {
        V positions=r.take(48*48*512);
        for(int t=0;t<n;t++){
            auto c=coords(t,gw);
            float row=c.row*47.f/(gh-1),col=c.col*47.f/(gw-1);
            int y=int(row),x=int(col);
            for(int v=0;v<2;v++)for(int u=0;u<2;u++){
                float tap=(v?row-y:1-(row-y))*(u?col-x:1-(col-x));
                int offset=(std::min(47,y+v)*48+std::min(47,x+u))*512;
                for(int j=0;j<512;j++)hidden[t*512+j]+=tap*positions[offset+j];
            }
        }
    }
    encode(r,hidden,gw,*this);
    checkpoint();
    normalize(r,hidden,512,true);
    V dense=linear(r,hidden,2048,2048,true);
    activate(dense,true);
    V encoded=linear(r,dense,2048,1280,true);
    if(r.offset*2!=boundary)throw 8;
    checkFeatures(encoded);
    height=gh/2;width=gw/2;
    photo=std::move(encoded);
    return width*height;
}

namespace {
// Slaney-normalized mel filters and a periodic Hann window, matching the original Whisper frontend.
V mel(const float* pcm,int length,int padded){
    const int frames=length/160;
    V filters(128*201,0),basis(402*400),out(padded*128,0);
    double edges[130];
    const double step=std::log(6.4)/27.;
    const double maxMel=15.+std::log(8.)/step;
    for(int i=0;i<130;i++){
        const double m=i*maxMel/129.;
        edges[i]=m<15?m*(200./3.):1000.*std::exp((m-15)*step);
    }
    for(int k=0;k<128;k++)for(int j=0;j<201;j++){
        const double hz=j*40.;
        const double rise=(hz-edges[k])/(edges[k+1]-edges[k]);
        const double fall=(edges[k+2]-hz)/(edges[k+2]-edges[k+1]);
        filters[k*201+j]=float(2*std::max(0.,std::min(rise,fall))/(edges[k+2]-edges[k]));
    }
    for(int j=0;j<400;j++){
        double t=2*M_PI*j/400.,hann=.5-.5*std::cos(t);
        for(int i=0;i<201;i++){
            basis[i*400+j]=float(hann*std::cos(t*i));
            basis[(i+201)*400+j]=float(-hann*std::sin(t*i));
        }
    }
    float highest=-10.f;
    for(int first=0;first<frames;first+=128){
        const int n=std::min(frames-first,128);
        V audio(n*400),fft(n*402),power(n*201);
        for(int t=0;t<n;t++)for(int j=0;j<400;j++){
            int i=(first+t)*160+j-200;
            if(i<0)i=-i;if(i>=length)i=2*length-2-i;
            audio[t*400+j]=pcm[i];
        }
        mul(audio.data(),basis.data(),fft.data(),n,400,402);
        for(int t=0;t<n;t++)for(int j=0;j<201;j++){
            float a=fft[t*402+j],b=fft[t*402+201+j];
            power[t*201+j]=a*a+b*b;
        }
        mul(power.data(),filters.data(),out.data()+first*128,n,201,128);
        for(int t=0;t<n;t++){
            float* f=out.data()+(first+t)*128;
            for(int j=0;j<128;j++){
                f[j]=std::log10(std::max(1.e-10f,f[j]));
                highest=std::max(highest,f[j]);
            }
            for(int j=0;j<128;j++)f[j]=(std::max(f[j],highest-8)+4)*.25f;
        }
    }
    return out;
}
// Causal time padding (2,0), symmetric mel padding (1,1). Tile im2col to avoid large temporary allocations.
V conv(Reader& r,const V& input,int time,int bins,int channels){
    const int count=time/2*(bins/2),stride=channels*9;
    V weights=r.take(480*stride),b=r.take(480);
    V dst(count*480),columns(128*stride);
    for(int base=0;base<count;base+=128){
        int n=std::min(count-base,128);
        float* y=dst.data()+base*480;
        for(int index=0;index<n;index++){
            int t=2*((base+index)/(bins/2)),f=2*((base+index)%(bins/2));
            float *row=columns.data()+index*stride;
            for(int dy=0;dy<3;dy++)for(int dx=0;dx<3;dx++){
                const int freq=f+dy-1,step=t+dx-2;
                const float* src=step>=0 && freq>=0 && freq<bins ? input.data()+(step*bins+freq)*channels:nullptr;
                for(int j=0;j<channels;j++)row[j*9+dy*3+dx]=src?src[j]:0;
            }
        }
        mul(columns.data(),weights.data(),y,n,stride,480);
        for(int i=0;i<n;i++)for(int j=0;j<480;j++)y[i*480+j]+=b[j];
    }
    activate(dst,true);
    return dst;
}
V channelProj(Reader& r,const V& src,int in,bool activateOutput){
    V result=linear(r,src,in,1024);
    normalize(r,result,1024,true);
    if(activateOutput)activate(result);
    return result;
}
V temporalProj(Reader& r,const V& src){
    V dst(src.size(),0),weights=r.take(3*1024);
    for(size_t i=0;i<src.size();i++){
        int c=int(i%1024);
        for(int j=0;j<3;j++){
            const int delay=(2-j)*1024;
            if(i>=size_t(delay))dst[i]+=weights[c*3+j]*src[i-delay];
        }
    }
    normalize(r,dst,1024,true);activate(dst);return dst;
}
}
int OmniFeatures::encodeSound(const char* path,const float* pcm,int length){
    if(!std::all_of(pcm,pcm+length,[](float v){return std::isfinite(v) && std::abs(v)<=4;}))throw 9;
    checkpoint();
    Reader r(path,boundary);
    const int n=(length/160+7)/8;
    V hidden;
    // 24-token blocks with two preceding tokens cover all 14 frames of left context.
    V features=mel(pcm,length,n*8);
    V front(n*7680);
    size_t convStart=r.offset;
    for(int first=0;first<n;first+=24){
        checkpoint();
        const int start=std::max(0,first-2),end=std::min(n,first+24);
        V piece(features.begin()+start*8*128,features.begin()+end*8*128);
        int frames=(end-start)*8;
        r.offset=convStart;
        piece=conv(r,piece,frames,128,1);
        checkpoint();
        piece=conv(r,piece,frames/2,64,480);
        checkpoint();
        piece=conv(r,piece,frames/4,32,480);
        for(int t=first;t<end;t++)for(int c=0;c<480;c++)for(int f=0;f<16;f++)
            front[t*7680+c*16+f]=piece[((t-start)*16+f)*480+c];
    }
    hidden=linear(r,front,7680,512);
    residual(hidden,r.take(n*512));
    r.offset+=(32768-n)*512;
    encode(r,hidden,0,*this);
    normalize(r,hidden,512);
    for(int block=0;block<4;block++){
        checkpoint();
        V base=channelProj(r,hidden,block?1024:512,true);
        V mid=temporalProj(r,base);
        V result=channelProj(r,mid,1024,false);
        if(block==0)hidden=channelProj(r,hidden,512,false);
        residual(result,hidden);
        activate(result);
        hidden=std::move(result);
    }
    V projection=linear(r,hidden,1024,1280,true);
    activate(projection);
    V encoded=linear(r,projection,1280,1280,true);
    if(r.offset*2!=omniSize)throw 10;
    checkFeatures(encoded);
    speech=std::move(encoded);
    return n;
}
void OmniFeatures::insert(const int32_t* ids,int n,V& x){
    size_t v=0,a=0;
    for(int i=0;i<n;i++){
        if(ids[i]==128020){
            if(v==0)photoStart=i;
            if(i!=photoStart+int(v/1280) || v+1280>photo.size())throw 26;
            std::copy_n(photo.data()+v,1280,x.data()+i*1280);v+=1280;
        }else if(ids[i]==128036){
            if(a+1280>speech.size())throw 27;
            std::copy_n(speech.data()+a,1280,x.data()+i*1280);a+=1280;
        }
    }
    if(v!=photo.size() || a!=speech.size())throw 28;
    delta=std::max(height,width)-height*width;
}
int OmniFeatures::position(int t,int band)const {
    if(photoStart<0 || t<photoStart)return t;
    int index=t-photoStart;
    if(index>=height*width)return t+delta;
    if(band<60 && band%3==1)return photoStart+index/width;
    if(band<60 && band%3==2)return photoStart+index%width;
    return photoStart;
}
