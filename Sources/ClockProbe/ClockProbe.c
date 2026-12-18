#include "ClockProbe.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>

// Optional IOReport counters. No link-time dependency on the private ABI.
// Resolve every symbol before taking a subscription, fail closed on unknown layouts.
struct ClockReader {
    void *lib;
    CFDictionaryRef (*groups)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t);
    CFTypeRef (*subscribe)(void*,CFMutableDictionaryRef,CFMutableDictionaryRef*,uint64_t,CFTypeRef);
    CFDictionaryRef (*sample)(CFTypeRef,CFMutableDictionaryRef,CFTypeRef);
    CFDictionaryRef (*delta)(CFDictionaryRef,CFDictionaryRef,CFTypeRef);
    CFStringRef (*name)(CFDictionaryRef);
    int32_t (*count)(CFDictionaryRef);
    int64_t (*time)(CFDictionaryRef,int32_t);
    CFMutableDictionaryRef channels[2];
    CFTypeRef subscription[2];
    CFDictionaryRef last[2];
    double hz[3][64];
    int sizes[3];
};

void clock_reader_destroy(ClockReader *r) {
    if (!r) return;
    for (int i=0;i<2;i++) {
        if (r->last[i]) CFRelease(r->last[i]);
        if (r->subscription[i]) CFRelease(r->subscription[i]);
        if (r->channels[i]) CFRelease(r->channels[i]);
    }
    if (r->lib) dlclose(r->lib);
    free(r);
}

ClockReader *clock_reader_create(void) {
    ClockReader *r=calloc(1,sizeof(*r));
    if (!r) return NULL;
    r->lib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LAZY|RTLD_LOCAL);
    if (!r->lib) goto fail;
#define LOAD(member,symbol) if (!(r->member=dlsym(r->lib,"IOReport" #symbol))) goto fail
    LOAD(groups,CopyChannelsInGroup);
    LOAD(subscribe,CreateSubscription);
    LOAD(sample,CreateSamples);
    LOAD(delta,CreateSamplesDelta);
    LOAD(name,ChannelGetChannelName);
    LOAD(count,StateGetCount);
    LOAD(time,StateGetResidency);
#undef LOAD
    io_service_t pmgr=IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"));
    if (!pmgr) goto fail;
    CFStringRef keys[]={CFSTR("voltage-states1-sram"),CFSTR("voltage-states5-sram"),CFSTR("voltage-states9")};
    for(int i=0;i<3;i++) {
        CFDataRef d=IORegistryEntryCreateCFProperty(pmgr,keys[i],NULL,0);
        if(!d) continue;
        if(CFGetTypeID(d)==CFDataGetTypeID() && CFDataGetLength(d)%8==0) {
            for(CFIndex j=0;j<CFDataGetLength(d) && r->sizes[i]<64;j+=8) {
                uint32_t hz;
                memcpy(&hz,CFDataGetBytePtr(d)+j,4);
                if(hz>100000000) r->hz[i][r->sizes[i]++]=hz/1e9;
            }
        }
        CFRelease(d);
    }
    IOObjectRelease(pmgr);
    for(int i=0;i<2;i++) {
        CFDictionaryRef d=r->groups(i?CFSTR("GPU Stats"):CFSTR("CPU Stats"),
          i?CFSTR("GPU Performance States"):CFSTR("CPU Core Performance States"),0,0,0);
        if(!d) continue;
        r->channels[i]=CFDictionaryCreateMutableCopy(NULL,0,d);
        CFRelease(d);
        CFMutableDictionaryRef active=NULL;
        r->subscription[i]=r->subscribe(NULL,r->channels[i],&active,0,NULL);
        if(active) CFRelease(active);
    }
    return r;
fail:
    clock_reader_destroy(r);
    return NULL;
}

// Residency-weighted mean during active states. Exclude idle and powered-off time.
void clock_reader_sample(ClockReader *r,double *cpu,double *gpu) {
    *cpu=*gpu=0;
    if(!r) return;
    for(int i=0;i<2;i++) {
        if(!r->subscription[i]) continue;
        CFDictionaryRef curr=r->sample(r->subscription[i],r->channels[i],NULL);
        if(!curr) continue;
        CFDictionaryRef prev=r->last[i];
        r->last[i]=curr;
        if(!prev) continue;
        CFDictionaryRef d=r->delta(prev,curr,NULL);
        CFRelease(prev);
        if(!d) continue;
        CFArrayRef channels=CFDictionaryGetValue(d,CFSTR("IOReportChannels"));
        double sum=0,total=0;
        for(int j=0;channels && j<CFArrayGetCount(channels);j++) {
            CFDictionaryRef c=CFArrayGetValueAtIndex(channels,j);
            CFStringRef name=r->name(c);
            if(!name) continue;
            int k=CFStringHasPrefix(name,CFSTR("ECPU"))?0:CFStringHasPrefix(name,CFSTR("PCPU"))?1:
                  CFEqual(name,CFSTR("GPUPH"))?2:-1;
            if(k<0 || (k==2)!=i) continue;
            int offset=i?1:2, n=r->count(c)-offset;
            if(n<r->sizes[k] || n>64 || (!i && n!=r->sizes[k])) continue;
            for(int s=0;s<r->sizes[k];s++) {
                int64_t t=r->time(c,s+offset);
                if(t>0) { sum+=r->hz[k][s]*t; total+=t; }
            }
        }
        if(total>0) *(i?gpu:cpu)=sum/total;
        CFRelease(d);
    }
}
