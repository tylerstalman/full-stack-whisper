#include "Input.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <mach/mach_time.h>
#include <atomic>
#include <algorithm>
#include <cstring>
#include <memory>
#include <IOKit/IOKitLib.h>
#include <vector>

// The real-time callback only renders and copies to a bounded single-writer queue.
// All allocation, metering and conversion happen off the real-time thread.
struct TWInput {
    static constexpr uint32_t capacity = 1u << 20, mask=capacity-1;
    AudioUnit unit=nullptr;
    double rate=0;
    std::atomic<bool> enabled{false}, failed{false};
    std::atomic<uint64_t> first{0};
    std::atomic<uint32_t> produced{0}, consumed{0};
    float ring[capacity]{};
    float scratch[32768]{};
    ~TWInput(){
        if(unit){
            twStop(this);
            AudioUnitUninitialize(unit);
            AudioComponentInstanceDispose(unit);
        }
    }
    void push(const float *data,uint32_t n,uint64_t time){
        if(!enabled.load(std::memory_order_acquire) || !n) return;
        auto index=produced.load(std::memory_order_relaxed);
        if(n>capacity || index-consumed.load(std::memory_order_acquire)>capacity-n){
            failed=true;
            return;
        }
        auto part=std::min(n,capacity-(index&mask));
        memcpy(ring+(index&mask),data,part*sizeof(float));
        if(n>part) memcpy(ring,data+part,(n-part)*sizeof(float));
        if(!first.load(std::memory_order_relaxed)) first.store(time);
        produced.store(index+n,std::memory_order_release);
    }
};
static OSStatus receive(void *ctx, AudioUnitRenderActionFlags *flags,
 const AudioTimeStamp *stamp,UInt32,UInt32 n,AudioBufferList*){
    auto *p=static_cast<TWInput*>(ctx);
    if(!p->enabled.load(std::memory_order_acquire))return noErr;
    if(n>32768){p->failed=true;return noErr;}
    AudioBufferList audio={1,{{1,n*UInt32(sizeof(float)),p->scratch}}};
    auto status=AudioUnitRender(p->unit,flags,stamp,1,n,&audio);
    if(status==noErr){
        p->push(p->scratch,std::min(n,audio.mBuffers[0].mDataByteSize/4),mach_absolute_time());
    }else if(status!=kAudioUnitErr_CannotDoInCurrentContext) p->failed=true;
    return noErr;
}
static bool matches(AudioDeviceID device,CFStringRef prefix){
    AudioObjectPropertyAddress address{kAudioObjectPropertyName,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
    CFStringRef name=nullptr;
    UInt32 size=sizeof(name);
    if(AudioObjectGetPropertyData(device,&address,0,nullptr,&size,&name)||!name)return false;
    const bool match=CFStringHasPrefix(name,prefix) && CFStringHasSuffix(name,CFSTR("Microphone"));
    CFRelease(name);
    return match;
}
static bool laptopOpen(){
    io_service_t root=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOPMrootDomain"));
    if(!root)return false;
    CFTypeRef closed=IORegistryEntryCreateCFProperty(root,CFSTR("AppleClamshellState"),kCFAllocatorDefault,0);
    IOObjectRelease(root);
    bool open=closed && CFEqual(closed,kCFBooleanFalse);
    if(closed)CFRelease(closed);
    return open;
}
int twPreferLaptop(int enabled,int studioDefault,int lidOpen,int laptopAvailable){
    return enabled && studioDefault && lidOpen && laptopAvailable;
}
uint32_t twPreferredInput(uint32_t systemInput,int preferLaptop){
    if(!preferLaptop || !systemInput)return systemInput;
    bool studio=matches(systemInput,CFSTR("Studio Display"));
    if(!studio)return systemInput;
    bool open=laptopOpen();
    if(!open)return systemInput;
    AudioObjectPropertyAddress a{kAudioHardwarePropertyDevices,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
    UInt32 size=0;
    if(AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&a,0,nullptr,&size))return systemInput;
    std::vector<AudioDeviceID> devices(size/sizeof(AudioDeviceID));
    if(AudioObjectGetPropertyData(kAudioObjectSystemObject,&a,0,nullptr,&size,devices.data()))return systemInput;
    for(auto d:devices){
        if(!matches(d,CFSTR("MacBook")))continue;
        a.mSelector=kAudioDevicePropertyTransportType;
        UInt32 transport=0;size=sizeof(transport);
        bool available=AudioObjectGetPropertyData(d,&a,0,nullptr,&size,&transport)==0 && transport==kAudioDeviceTransportTypeBuiltIn;
        if(twPreferLaptop(preferLaptop,studio,open,available))return d;
    }
    return systemInput;
}
TWInput *twPrepare(uint32_t dev){
    auto p=std::make_unique<TWInput>();
    AudioComponentDescription desc{kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0};
    auto component=AudioComponentFindNext(nullptr,&desc);
    if(!component || AudioComponentInstanceNew(component,&p->unit))return nullptr;
    auto au=p->unit;
    UInt32 on=1,off=0;
    if(AudioUnitSetProperty(au,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&on,sizeof(on)) ||
       AudioUnitSetProperty(au,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Output,0,&off,sizeof(off)))return nullptr;
    UInt32 size;
    if(!dev ||
       AudioUnitSetProperty(au,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&dev,sizeof(dev))) return nullptr;
    AudioStreamBasicDescription hw{};
    size=sizeof(hw);
    if(AudioUnitGetProperty(au,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,1,&hw,&size) ||
       !hw.mChannelsPerFrame || hw.mSampleRate<8000 || hw.mSampleRate>384000)return nullptr;
    p->rate=hw.mSampleRate;
    AudioStreamBasicDescription mono{p->rate,kAudioFormatLinearPCM,kAudioFormatFlagsNativeFloatPacked,4,1,4,1,32,0};
    if(AudioUnitSetProperty(au,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Output,1,&mono,sizeof(mono)))return nullptr;
    if(hw.mChannelsPerFrame>1){
        SInt32 firstChannel=0;
        if(AudioUnitSetProperty(au,kAudioOutputUnitProperty_ChannelMap,kAudioUnitScope_Output,1,&firstChannel,sizeof(firstChannel)))return nullptr;
    }
    AURenderCallbackStruct callback{receive,p.get()};
    if(AudioUnitSetProperty(au,kAudioOutputUnitProperty_SetInputCallback,kAudioUnitScope_Global,0,&callback,sizeof(callback)) ||
       AudioUnitInitialize(au))return nullptr;
    // Initialize resources only. No AudioOutputUnitStart until a dictation gesture.
    return p.release();
}
int twStart(TWInput *p){
    p->produced=0;p->consumed=0;p->failed=false;p->first=0;
    p->enabled=true;
    auto result=AudioOutputUnitStart(p->unit);
    if(result)p->enabled=false;
    return result;
}
void twStop(TWInput *p){
    if(p->enabled.exchange(false))AudioOutputUnitStop(p->unit);
}
int twRunning(TWInput *p){
    UInt32 running=0,size=sizeof(running);
    if(AudioUnitGetProperty(p->unit,kAudioOutputUnitProperty_IsRunning,kAudioUnitScope_Global,0,&running,&size))return -1;
    return running;
}
int twFailed(TWInput *p){return p->failed.load();}
uint64_t twFirst(TWInput *p){return p->first.load();}
double twRate(TWInput *p){return p->rate;}
void twDestroy(TWInput *p){delete p;}
uint32_t twRead(TWInput *p,float *out,uint32_t limit){
    auto start=p->consumed.load(std::memory_order_relaxed);
    auto count=std::min(limit,p->produced.load(std::memory_order_acquire)-start);
    if(!count)return 0;
    auto part=std::min(count,TWInput::capacity-(start&TWInput::mask));
    memcpy(out,p->ring+(start&TWInput::mask),part*sizeof(float));
    if(count>part)memcpy(out+part,p->ring,(count-part)*sizeof(float));
    p->consumed.store(start+count,std::memory_order_release);
    return count;
}
int twBufferTest(){
    auto p=std::make_unique<TWInput>();
    float x[4]={1,2,3,4},y[4]={};
    p->push(x,4,1);
    if(twRead(p.get(),y,4)||twFirst(p.get()))return 1;
    p->consumed=p->produced=TWInput::capacity-2;
    p->enabled=true;
    p->push(x,4,100);
    if(twRead(p.get(),y,4)!=4 || memcmp(x,y,sizeof(x)) || twFirst(p.get())!=100)return 2;
    p->enabled=false;
    p->push(x,4,200);
    if(twRead(p.get(),y,4))return 3;
    return 0;
}
