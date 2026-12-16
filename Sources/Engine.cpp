#include <whisper.h>
#include <ggml-backend.h>
#include <string>
#include <vector>
#include <cstdio>
#include <cmath>
#include <algorithm>
#include <poll.h>
#include <unistd.h>

// The only packet that can follow an in-flight preview is a cancellation.
// Never interrupt the final pass. Don't check the pipe on every Metal operation.
static bool superseded(void *) {
    pollfd fd{STDIN_FILENO, POLLIN, 0};
    return poll(&fd, 1, 0) > 0;
}
int main(int argc,char **argv){
 if(argc<3) return 1;
 ggml_backend_load_all_from_path(argv[2]);
 auto cp=whisper_context_default_params();
 cp.use_gpu=argc==3;
 auto ctx=whisper_init_from_file_with_params(argv[1],cp);
 if(!ctx)return 2;
 uint32_t n,m;
 while(fread(&n,4,1,stdin)==1 && fread(&m,4,1,stdin)==1){
  if(n==0 && m==0) continue; // cancellation marker, no response
  const bool preview = (n & 0x80000000u) != 0;
  n &= 0x7fffffffu;
  if(n>16000*605 || m>8192) break;
  std::string hint(m,' ');
  std::vector<float> x(n);
  if(fread(hint.data(),1,m,stdin)!=m||fread(x.data(),4,n,stdin)!=n)break;
  float peak=0; int voiced=0;
  for(auto v:x){peak=std::max(peak,fabsf(v)); voiced+=fabsf(v)>.002f;}
  std::string result;
  if(peak>.006 && voiced>200 && n>4000){
   for(auto &v:x)v*=std::min(12.f,.93f/peak);
   x.resize(std::max(n+3200,19200u),0);
   auto p=whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH);
   p.beam_search.beam_size=3;
   p.language="en"; p.n_threads=6;p.no_context=true;
   p.print_progress=p.print_realtime=p.print_timestamps=p.print_special=false;
   p.suppress_nst=true; p.initial_prompt=hint.c_str();
   p.temperature_inc=0;
   if(preview) p.abort_callback = superseded;
   const int status = whisper_full(ctx,p,x.data(),(int)x.size());
   if(status && !(preview && superseded(nullptr))) return 3;
   for(int j=0;!status && j<whisper_full_n_segments(ctx);j++)
    if(whisper_full_get_segment_no_speech_prob(ctx,j)<.8f)
     result+=whisper_full_get_segment_text(ctx,j);
  }
  uint32_t size=result.size();
  fwrite(&size,4,1,stdout); fwrite(result.data(),1,size,stdout); fflush(stdout);
 }
 whisper_free(ctx);
}
