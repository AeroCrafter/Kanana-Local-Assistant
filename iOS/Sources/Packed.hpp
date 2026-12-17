#pragma once
#include <sys/sysctl.h>
#include <arm_neon.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <dispatch/dispatch.h>
#include <vector>

// All projection dimensions and tensor boundaries are multiples of 64.
// Store two groups of 32 for int4, one group of 64 for int8.
namespace compact {
template<int bits> struct Block {
    float scale;
    int8_t data[bits==8?64:16];
};
template<int bits> constexpr int width=bits==8?64:32;
template<int bits> constexpr size_t size(size_t elements){return elements/width<bits>*sizeof(Block<bits>);}
template<int bits> inline Block<bits> encode(const float *x){
    constexpr int k=width<bits>, bound=bits==8?127:7;
    float peak=0;
    for(int j=0;j<k;j++)peak=std::max(peak,std::abs(x[j]));
    Block<bits> r{};
    if(peak==0)return r;
    float scale=peak/bound;
    // Minimize local reconstruction error while retaining symmetric signed codes.
    for(int it=0;it<(bits==8?1:2);it++){
        float sum=0; int sq=0;
        float inv=1/scale;
        for(int j=0;j<k;j++){
            int q=std::clamp(int(std::nearbyint(x[j]*inv)),-bound,bound);
            sum+=x[j]*q;sq+=q*q;
            if constexpr(bits==8)r.data[j]=int8_t(q);
            else if(j<16)r.data[j]=int8_t(q&15);
            else r.data[j-16]=int8_t(unsigned(uint8_t(r.data[j-16]))|((q&15)<<4));
        }
        if(!sq)break;
        scale=sum/sq;
    }
    r.scale=scale;
    return r;
}
inline void unpack16(int8x16_t q,float s,float *out){
    auto a=vmovl_s8(vget_low_s8(q)),b=vmovl_high_s8(q);
    vst1q_f32(out,vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(a))),s));
    vst1q_f32(out+4,vmulq_n_f32(vcvtq_f32_s32(vmovl_high_s16(a)),s));
    vst1q_f32(out+8,vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(b))),s));
    vst1q_f32(out+12,vmulq_n_f32(vcvtq_f32_s32(vmovl_high_s16(b)),s));
}
template<int bits> inline void decode(const Block<bits> *w,float *out,size_t n){
    for(size_t j=0;j<n;j+=width<bits>,w++){
        if constexpr(bits==8){
            for(int t=0;t<64;t+=16)unpack16(vld1q_s8(w->data+t),w->scale,out+j+t);
        }else{
            auto q=vld1q_s8(w->data);
            unpack16(vshrq_n_s8(vshlq_n_s8(q,4),4),w->scale,out+j);
            unpack16(vshrq_n_s8(q,4),w->scale,out+j+16);
        }
    }
}
// Compile the inner loop separately so older devices keep the portable path.
inline bool dotAvailable(){
    static const bool enabled=[]{
        int v=0;size_t n=sizeof(v);
        return sysctlbyname("hw.optional.arm.FEAT_DotProd",&v,&n,nullptr,0)==0 && v;
    }();
    return enabled;
}
template<int bits> __attribute__((target("dotprod"))) inline float fastRow(const Block<bits>* w,const Block<8>* act,int groups){
    float32x4_t sum={};
    for(int j=0;j<groups;j++){
        auto a=act[j].data;
        if constexpr(bits==8){
            const auto p=w[j].data;
            int32x4_t v={};
            for(int k=0;k<64;k+=16)v=vdotq_s32(v,vld1q_s8(p+k),vld1q_s8(a+k));
            sum=vfmaq_n_f32(sum,vcvtq_f32_s32(v),act[j].scale*w[j].scale);
        }else{
            for(int h=0;h<2;h++){
                auto z=vld1q_s8(w[2*j+h].data);
                auto v=vdotq_s32(vdupq_n_s32(0),vshrq_n_s8(vshlq_n_s8(z,4),4),vld1q_s8(a+32*h));
                v=vdotq_s32(v,vshrq_n_s8(z,4),vld1q_s8(a+32*h+16));
                sum=vfmaq_n_f32(sum,vcvtq_f32_s32(v),act[j].scale*w[2*j+h].scale);
            }
        }
    }
    return vaddvq_f32(sum);
}
inline int32x4_t dot16(int32x4_t s,int8x16_t a,int8x16_t b){
#if defined(__ARM_FEATURE_DOTPROD)
    return vdotq_s32(s,a,b);
#else
    return vpadalq_s16(s,vaddq_s16(vmull_s8(vget_low_s8(a),vget_low_s8(b)),vmull_high_s8(a,b)));
#endif
}
template<int bits> void mv(const Block<bits> *matrix,const float *x,float *y,int in,int out,int workers){
    std::vector<Block<8>> activation(in/64);
    for(int j=0;j<in;j+=64)activation[j/64]=encode<8>(x+j);
    auto act=activation.data();
    const int stride=in/width<bits>;
    bool fast=dotAvailable();
    dispatch_apply(workers,dispatch_get_global_queue(workers==4?QOS_CLASS_USER_INITIATED:QOS_CLASS_UTILITY,0),^(size_t part){
        for(int i=int(out*part/workers);i<int(out*(part+1)/workers);++i){
            auto w=matrix+i*stride;
            if(fast){y[i]=fastRow<bits>(w,act,in/64);continue;}
            float32x4_t sum={};
            for(int j=0;j<in/64;j++){
                auto a=act[j].data;
                if constexpr(bits==8){
                    auto p=w[j].data;
                    int32x4_t v={};
                    for(int k=0;k<64;k+=16)v=dot16(v,vld1q_s8(p+k),vld1q_s8(a+k));
                    sum=vfmaq_n_f32(sum,vcvtq_f32_s32(v),act[j].scale*w[j].scale);
                }else{
                    for(int h=0;h<2;h++){
                        auto z=vld1q_s8(w[2*j+h].data);
                        auto v=dot16(vdupq_n_s32(0),vshrq_n_s8(vshlq_n_s8(z,4),4),vld1q_s8(a+32*h));
                        v=dot16(v,vshrq_n_s8(z,4),vld1q_s8(a+32*h+16));
                        sum=vfmaq_n_f32(sum,vcvtq_f32_s32(v),act[j].scale*w[2*j+h].scale);
                    }
                }
            }
            y[i]=vaddvq_f32(sum);
        }
    });
}
}
