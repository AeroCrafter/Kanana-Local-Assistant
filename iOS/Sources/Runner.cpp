#include "Runner.h"
#include "Packed.hpp"
#include "Omni.hpp"
#include <sys/mman.h>
#include <arm_neon.h>
#include <dispatch/dispatch.h>
#include <memory>
#include <mach/mach.h>
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <vector>
#include <stdexcept>
using V=std::vector<float>;
namespace {
constexpr int D=1280, Q=4096, KV=1024, F=5760, H=128, N=128263;
constexpr int64_t bytes=2582974464LL;
struct Store {
    int fd=-1;
    const uint16_t *map=nullptr;
    V keys[32],values[32];
    int previous=0;
    OmniFeatures media;
    int lanes=4;
    int precision=16;
    std::vector<uint16_t> normTable;
    size_t normIndex=0;
    bool comparison=false;
    void *compressed=nullptr;
    size_t compactBytes=0;
    template<int bits> const compact::Block<bits>* at() const {
        return static_cast<const compact::Block<bits>*>(compressed)+(pos/2)/compact::width<bits>;
    }
    const uint16_t* expert=nullptr;
    static constexpr size_t expertCount=9338880;
    size_t patchSize()const{return expert?expertCount:patch.size();}
    bool reply=false;
    void guardWork(){
        const bool warm=media.checkpoint()!=0;
        lanes=(reply && !comparison && !compressed) ? (warm?1:2) : (warm?2:4);
    }
    void pace(int layer){
        if(!reply || layer%4!=0)return;
        // Space out bursts, including prompt ingestion, without skipping thermal checks.
        if(!comparison && !compressed)usleep(lanes==1 ? 18000 : 4000);
        else if(lanes==2)usleep(4000);
        else usleep(500);
        guardWork();
    }
    static void expand(const uint16_t *input,float *output,size_t count){
        for(size_t i=0;i<count;i++){
            const uint32_t raw=uint32_t(input[i])<<16;
            std::memcpy(output+i,&raw,sizeof(raw));
        }
    }
    void matvec(const float* x,float* y,int in,int out){
        if(pos+int64_t(in)*out*2>bytes)throw 2;
        if(compressed){
            if(in%64 || pos%128)throw 2;
            if(precision==8)compact::mv<8>(at<8>(),x,y,in,out,lanes);
            else compact::mv<4>(at<4>(),x,y,in,out,lanes);
            pos+=int64_t(in)*out*2;
            return;
        }
        const uint16_t *data=map+pos/2;
        const int workers=lanes;
        dispatch_apply(workers,dispatch_get_global_queue(workers==4?QOS_CLASS_USER_INITIATED:QOS_CLASS_UTILITY,0),^(size_t part){
            for(int i=int(out*part/workers);i<int(out*(part+1)/workers);++i){
                auto w=data+i*in;
                float32x4_t a={},b={},c={},d={};
                for(int j=0;j<in;j+=16){
                    auto u=vld1q_u16(w+j),v=vld1q_u16(w+j+8);
                    auto z=vdupq_n_u16(0);
                    a=vfmaq_f32(a,vreinterpretq_f32_u16(vzip1q_u16(z,u)),vld1q_f32(x+j));
                    b=vfmaq_f32(b,vreinterpretq_f32_u16(vzip2q_u16(z,u)),vld1q_f32(x+j+4));
                    c=vfmaq_f32(c,vreinterpretq_f32_u16(vzip1q_u16(z,v)),vld1q_f32(x+j+8));
                    d=vfmaq_f32(d,vreinterpretq_f32_u16(vzip2q_u16(z,v)),vld1q_f32(x+j+12));
                }
                y[i]=vaddvq_f32(vaddq_f32(vaddq_f32(a,b),vaddq_f32(c,d)));
            }
        });
        pos+=int64_t(in)*out*2;
    }
    int64_t pos=0;
    std::vector<uint16_t> packed;
    V weights;
    V patch;
    bool agent=false;
    size_t cursor=0;
    int operation=0;
    void addAdapter(const char *file) {
        if (!file || !*file) return;
        int entry=open(file,O_RDONLY|O_NOFOLLOW);
        if(entry<0)throw 10;
        struct stat st{};
        constexpr size_t len=1607680*sizeof(float);
        if(fstat(entry,&st)||!S_ISREG(st.st_mode)||st.st_size!=len){close(entry);throw 11;}
        patch.resize(1607680);
        const auto n=pread(entry,patch.data(),len,0);
        close(entry);
        if(n!=len)throw 12;
    }
    ~Store(){if(compressed)munmap(compressed,compactBytes);if(expert)munmap((void*)expert,expertCount*2);if(map)munmap((void*)map,bytes);if(fd>=0)close(fd);}
    void open_file(const char* name){
        fd=open(name,O_RDONLY|O_NOFOLLOW);
        struct stat st{};
        if(fd<0 || fstat(fd,&st)!=0 || st.st_size!=bytes || !S_ISREG(st.st_mode)) throw 1;
    }
    const float* read(size_t count){
        if(count>size_t(F)*D || pos+int64_t(count)*2>bytes)throw 2;
        weights.resize(count);
        if(map || compressed){
            // Small normalization vectors always keep their original BF16 values.
            if(compressed && (count>D || pos<int64_t(N)*D*2)){
                if(pos%128 || count%64)throw 2;
                if(precision==8)compact::decode<8>(at<8>(),weights.data(),count);
                else compact::decode<4>(at<4>(),weights.data(),count);
            }else if(!normTable.empty()){
                if(normIndex+count>normTable.size())throw 2;
                expand(normTable.data()+normIndex,weights.data(),count);
                normIndex+=count;
            }else expand(map+pos/2,weights.data(),count);
            pos+=2*count;
            return weights.data();
        }
        packed.resize(count);
        size_t length=count*2;char *ptr=reinterpret_cast<char*>(packed.data());
        while(length){
            auto n=pread(fd,ptr,length,pos);
            if(n<=0)throw 3;
            pos+=n;ptr+=n;length-=n;
        }
        for(size_t i=0;i<count;i++){
            uint32_t raw=uint32_t(packed[i])<<16;
            std::memcpy(weights.data()+i,&raw,sizeof(raw));
        }
        return weights.data();
    }
    const float* embedding(int id){
        if(id<0||id>=N)throw 4;
        pos=int64_t(id)*D*2;
        return read(D);
    }
    void project(const V& x,V& y,int n,int in,int out){
        y.resize(n*out);
        if((map || compressed) && n==1){
            matvec(x.data(),y.data(),in,out);
        }else{
            // Bound the BF16 -> FP32 working buffer. The output stride stays unchanged.
            const int rows=(map || compressed)?std::max(64,((1024*1024/in)/64)*64):out;
            for(int offset=0;offset<out;offset+=rows){
                int block=std::min(rows,out-offset);
                auto w=read(size_t(in)*block);
                cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,n,block,in,1,x.data(),in,w,in,0,y.data()+offset,out);
            }
        }
        const int idx=operation++, layer=idx/7, slot=idx%7;
        if (!patchSize() || (agent ? layer<16 : (layer<22||!(slot==0||slot==2||slot==3||slot==6)))) return;
        const int rank=agent?16:8;
        size_t length=size_t(in+out)*rank;
        if(cursor+length>patchSize())throw 13;
        // The expert is mapped read-only. Only the current pair of matrices is expanded.
        if(expert){
            weights.resize(length);
            expand(expert+cursor,weights.data(),length);
        }
        const float *A=expert?weights.data():patch.data()+cursor;
        const float *B=A+in*rank;
        V h(n*rank);
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,n,rank,in,1,x.data(),in,A,rank,0,h.data(),rank);
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,n,out,rank,agent?2.f:1.f,h.data(),rank,B,out,1,y.data(),out);
        cursor+=size_t(in+out)*rank;
    }
};
void norm(const V& in,V& out,int size,const float *weight){
    out.resize(in.size());
    for(size_t i=0;i<in.size();i+=size){
        float sq=0;
        vDSP_svesq(in.data()+i,1,&sq,size);
        float scale=1/std::sqrt(sq/size+1e-6f);
        for(int j=0;j<size;j++)out[i+j]=in[i+j]*scale*weight[j];
    }
}
void rope(V& q,V& k,int n,bool full,int start,const OmniFeatures& media){
    const float factor=40, base=10000;
    const float low=std::floor(H*std::log(4096/(32*2*M_PI))/(2*std::log(base)));
    const float high=std::ceil(H*std::log(4096/(2*M_PI))/(2*std::log(base)));
    float freq[H/2];
    for(int j=0;j<H/2;j++){
        float ramp=full?std::clamp((j-low)/(high-low),0.f,1.f):0.f;
        freq[j]=(1-ramp+ramp/factor)*std::pow(base,-2.f*j/H);
    }
    const float scl=full?1+0.1f*std::log(factor):1;
    for(int t=0;t<n;t++){
        float cs[64],sn[64];
        for(int j=0;j<64;j++){
            const int pos=media.position(start+t,j);
            cs[j]=std::cos(pos*freq[j])*scl;sn[j]=std::sin(pos*freq[j])*scl;
        }
        for(int h=0;h<40;h++){
            float *p=h<32?q.data()+t*Q+h*H:k.data()+t*KV+(h-32)*H;
            for(int j=0;j<64;j++){
                float a=p[j],b=p[j+64];
                p[j]=a*cs[j]-b*sn[j];p[j+64]=b*cs[j]+a*sn[j];
            }
        }
    }
}
void attention(const V& q,const V& k,const V& v,V& y,int n){
    y.resize(size_t(n)*Q); int m=int(k.size()/KV);V a(n*m);
    for(int h=0;h<32;h++){
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,n,m,H,1/std::sqrt(float(H)),q.data()+h*H,Q,k.data()+(h/4)*H,KV,0,a.data(),m);
        for(int t=0;t<n;t++){
            float *row=a.data()+m*t;int last=m-n+t;
            float peak=*std::max_element(row,row+last+1);
            float sum=0;
            for(int j=0;j<=last;j++){row[j]=std::exp(row[j]-peak);sum+=row[j];}
            for(int j=0;j<=last;j++) row[j]/=sum;
            std::fill(row+last+1,row+m,0);
        }
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,n,H,m,1,a.data(),m,v.data()+(h/4)*H,KV,0,y.data()+h*H,Q);
    }
}
}
static V forward(Store& f, const int32_t *ids,int n){
        f.guardWork();
        f.normIndex=0;f.operation=0; f.cursor=0;
        V x(n*D),a,q,k,v,o,tmp,g,u;
        for(int i=0;i<n;i++)std::memcpy(x.data()+i*D,f.embedding(ids[i]),D*sizeof(float));
        if(f.previous==0)f.media.insert(ids,n,x);
        f.pos=int64_t(N)*D*2;
        auto nw=f.read(D);V end(nw,nw+D);
        for(int i=0;i<32;i++){
            f.guardWork();
            f.pace(i);
            norm(x,a,D,f.read(D));
            f.project(a,q,n,D,Q);f.project(a,k,n,D,KV);f.project(a,v,n,D,KV);
            norm(q,q,H,f.read(H));norm(k,k,H,f.read(H));
            rope(q,k,n,(i+1)%4==0,f.previous,f.media);
            auto &kc=f.keys[i], &vc=f.values[i];
            // A large prefix followed by one token used to double every layer's cache.
            // Reserve virtual space once. Pages are committed as tokens are appended.
            if((f.map || f.compressed) && f.previous==0){
                kc.reserve(1024*KV);vc.reserve(1024*KV);
            }
            kc.insert(kc.end(),k.begin(),k.end());vc.insert(vc.end(),v.begin(),v.end());
            attention(q,kc,vc,o,n);
            f.project(o,tmp,n,Q,D);vDSP_vadd(x.data(),1,tmp.data(),1,x.data(),1,x.size());
            if(n>1)f.guardWork();
            norm(x,a,D,f.read(D));f.project(a,g,n,D,F);f.project(a,u,n,D,F);
            int count=n*F;tmp.resize(count);
            vDSP_vneg(g.data(),1,tmp.data(),1,count);
            vvexpf(tmp.data(),tmp.data(),&count);
            for(int j=0;j<count;j++)g[j]=g[j]*u[j]/(1+tmp[j]);
            f.project(g,tmp,n,F,D);vDSP_vadd(x.data(),1,tmp.data(),1,x.data(),1,x.size());
        }
        if(!f.normTable.empty() && f.normIndex!=f.normTable.size())throw 6;
        if(f.pos!=bytes||f.cursor!=f.patchSize()||f.operation!=224)throw 6;
        norm(x,a,D,end.data());
        f.previous+=n;
        return a;
}
extern "C" int kt_run(const char *file, const char *adapter,const int32_t *ids,int32_t n,const int32_t *output,float *scores){
    return kt_run_guarded(file,adapter,ids,n,output,scores,nullptr);
}
extern "C" int kt_run_guarded(const char *file, const char *adapter,const int32_t *ids,int32_t n,
                              const int32_t *output,float *scores,ka_guard_t check){
    if(!file||!ids||!scores||!output||n<1||n>256)return -1;
    try {
        Store f;f.media.guard=check;f.guardWork();f.open_file(file);f.addAdapter(adapter);
        V a=forward(f,ids,n);
        for(int i=0;i<5;i++){
            scores[i]=cblas_sdot(D,a.data()+D*(n-1),1,f.embedding(output[i]),1);
            if(!std::isfinite(scores[i]))return -7;
        }
        return 0;
    } catch(int err){return err<0?err:-err;}catch(...){return -9;}
}
extern "C" void *ka_open(const char* path){
    try{
        auto f=std::make_unique<Store>();
        f->open_file(path);
        void* ptr=mmap(nullptr,bytes,PROT_READ,MAP_PRIVATE,f->fd,0);
        if(ptr==MAP_FAILED)return nullptr;
        f->map=static_cast<const uint16_t*>(ptr);
        return f.release();
    }catch(...){return nullptr;}
}
extern "C" void ka_reply_mode(void *p){
    if(p)static_cast<Store*>(p)->reply=true;
}
extern "C" void ka_close(void* p){delete static_cast<Store*>(p);}
extern "C" int32_t ka_next(void *p,const int32_t *ids,int32_t n){
    try{
        if(!p||!ids||n<1||n>928)return -1;
        Store &f=*static_cast<Store*>(p);
        if(f.previous+n>1024)return -2;
        auto a=forward(f,ids,n);
        f.guardWork();
        V scores(128034); f.pos=0;
        f.matvec(a.data()+D*(n-1),scores.data(),D,int(scores.size()));
        auto best=std::max_element(scores.begin(),scores.end());
        if(!std::isfinite(*best))return -3;
        return int(best-scores.begin());
    }catch(int e){return e<0?e:-4;}catch(...){return -4;}
}

extern "C" int32_t ka_adapter(void *handle,const char* file){
    if(!handle||!file)return -1;
    try{
        Store& f=*static_cast<Store*>(handle);
        if(f.previous||f.patchSize())return -1;
        Store raw;
        raw.fd=open(file,O_RDONLY|O_NOFOLLOW);
        struct stat st{};
        constexpr size_t count=9338880;
        if(raw.fd<0 || fstat(raw.fd,&st) || !S_ISREG(st.st_mode) || st.st_size!=count*2)return -2;
        void* view=mmap(nullptr,count*2,PROT_READ,MAP_PRIVATE,raw.fd,0);
        if(view==MAP_FAILED)return -3;
        f.expert=static_cast<const uint16_t*>(view);
        f.agent=true;
        return 0;
    }catch(...){return -3;}
}

extern "C" int32_t ka_image(void* handle,const char* file,const uint8_t* rgb,int32_t w,int32_t h,int32_t size){
    if(!handle||!file||!rgb||w<32||h<32||w>1024||h>1024||w%32||h%32||w*h>262144||size!=w*h*3)return -20;
    Store& f=*static_cast<Store*>(handle);
    if(f.previous || !f.media.photo.empty())return -21;
    try{return f.media.encodePhoto(file,rgb,w,h);}catch(int e){return e<0?e:-22;}catch(...){return -22;}
}
extern "C" int32_t ka_audio(void* handle,const char* file,const float* pcm,int32_t len){
    if(!handle||!file||!pcm||len<400||len>480000)return -23;
    Store& f=*static_cast<Store*>(handle);
    if(f.previous || !f.media.speech.empty())return -24;
    try{return f.media.encodeSound(file,pcm,len);}catch(int e){return e<0?e:-25;}catch(...){return -25;}
}

extern "C" void ka_set_guard(void *handle,ka_guard_t callback){
    if(handle)static_cast<Store*>(handle)->media.guard=callback;
}
extern "C" uint64_t ka_footprint(void){
    task_vm_info_data_t info{};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return 0;
    return info.phys_footprint;
}

extern "C" int ka_pack(const char* source,const char* destination,int bits,ka_guard_t check){
    if(bits!=4 && bits!=8)return -1;
    std::unique_ptr<Store> f(static_cast<Store*>(ka_open(source)));
    if(!f)return -2;
    int fd=open(destination,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
    if(fd<0)return -3;
    int status=0;
    try{
        constexpr size_t chunk=1<<20;
        V tmp(chunk);
        std::vector<compact::Block<8>> a(chunk/64);
        std::vector<compact::Block<4>> b(chunk/32);
        for(size_t j=0;j<bytes/2;j+=chunk){
            int mode=check?check():0;
            if(mode<0){status=mode;break;}
            size_t n=std::min(chunk,size_t(bytes/2)-j);
            Store::expand(f->map+j,tmp.data(),n);
            if(bits==8)for(size_t k=0;k<n;k+=64)a[k/64]=compact::encode<8>(tmp.data()+k);
            else for(size_t k=0;k<n;k+=32)b[k/32]=compact::encode<4>(tmp.data()+k);
            auto ptr=bits==8?(void*)a.data():(void*)b.data();
            size_t len=bits==8?compact::size<8>(n):compact::size<4>(n);
            if(write(fd,ptr,len)!=ssize_t(len)){status=-4;break;}
            if(mode>0)usleep(4000);
        }
    }catch(...){status=-5;}
    if(close(fd) && !status)status=-6;
    if(status)unlink(destination);
    return status;
}
extern "C" int ka_compact(void* p,const char* file,int bits){
    if(!p||(bits!=4 && bits!=8))return -1;
    auto &f=*static_cast<Store*>(p);
    if(f.previous || f.compressed || f.expert)return -1;
    size_t n=bits==8?compact::size<8>(bytes/2):compact::size<4>(bytes/2);
    int fd=open(file,O_RDONLY|O_NOFOLLOW);
    if(fd<0)return -2;
    struct stat st{};
    void* data=MAP_FAILED;
    if(!fstat(fd,&st) && S_ISREG(st.st_mode) && st.st_size==n)data=mmap(nullptr,n,PROT_READ,MAP_PRIVATE,fd,0);
    close(fd);
    if(data==MAP_FAILED)return -3;
    f.compressed=data;f.compactBytes=n;f.precision=bits;
    return 0;
}

extern "C" void ka_comparison(void* p){if(p)static_cast<Store*>(p)->comparison=true;}
extern "C" void* ka_open_quant(const char* file,int bits,const void* norms,int length){
    if(!norms || length!=2*(D+32*(2*D+2*H)))return nullptr;
    try {
        auto f=std::make_unique<Store>();
        if(ka_compact(f.get(),file,bits)!=0)return nullptr;
        f->normTable.resize(length/2);
        std::memcpy(f->normTable.data(),norms,length);
        return f.release();
    } catch(...) {return nullptr;}
}
