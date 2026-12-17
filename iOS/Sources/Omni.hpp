#pragma once
#include <cstdint>
#include <vector>

struct OmniFeatures {
    std::vector<float> photo, speech;
    int32_t (*guard)()=nullptr;
    int checkpoint()const{
        const int state=guard?guard():0;
        if(state<0)throw state;
        return state;
    }
    int height=0,width=0;
    int photoStart=-1;
    int delta=0;
    int encodePhoto(const char*,const uint8_t*,int,int);
    int encodeSound(const char*,const float*,int);
    void insert(const int32_t*,int,std::vector<float>&);
    int position(int t,int band) const;
};
