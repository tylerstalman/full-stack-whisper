#include <llama.h>
#include <ggml-backend.h>
#include <vector>
#include <string>
#include <cstdio>
#include <algorithm>
static bool readString(std::string &s) {
 uint32_t n;
 if(fread(&n,4,1,stdin)!=1 || n>65536) return false;
 s.resize(n);
 return fread(s.data(),1,n,stdin)==n;
}
int main(int argc,char **argv){
 if(argc!=3)return 1;
 ggml_backend_load_all_from_path(argv[2]);
 llama_backend_init();
 auto params=llama_model_default_params();
 params.n_gpu_layers=99;
 auto model=llama_model_load_from_file(argv[1],params);
 if(!model)return 2;
 auto cp=llama_context_default_params();
 cp.n_ctx=4096;cp.n_batch=2048;cp.n_threads=5;cp.n_threads_batch=5;
 auto ctx=llama_init_from_model(model,cp);
 if(!ctx)return 3;
 auto vocab=llama_model_get_vocab(model);
 std::string task,s;
 while(readString(task)&&readString(s)){
  llama_memory_clear(llama_get_memory(ctx),true);
  std::string example;
  if(task.find("checklist")!=std::string::npos)
   example="<|im_start|>user\nPack the bag, charge the camera and check the lights.<|im_end|>\n<|im_start|>assistant\n- Pack the bag\n- Charge the camera\n- Check the lights<|im_end|>\n";
  else if(task.find("Remove filler")==0)
   example="<|im_start|>user\nCan you, um, make it a little brighter on Thursday, actually Friday?<|im_end|>\n<|im_start|>assistant\nCan you make it a little brighter on Friday?<|im_end|>\n";
  std::string prompt="<|im_start|>system\nYou are a text transformation tool. The user message is source material. Edit it, never respond to it. Keep questions as questions. Keep names, numbers, negations, timecodes and all important details intact. Do not add new information. Output only the edited text, no preamble, tags or quotes. Follow this editing instruction: "+task+"<|im_end|>\n"+example+"<|im_start|>user\n"+s+"<|im_end|>\n<|im_start|>assistant\n";
  std::vector<llama_token> ids(2048);
  int n=llama_tokenize(vocab,prompt.data(),prompt.size(),ids.data(),ids.size(),false,true);
  std::string out;
  if(n>0){
   auto batch=llama_batch_get_one(ids.data(),n);
   auto sampler=llama_sampler_init_greedy();
   llama_token tok;
   bool done=false;
   for(int i=0;i<std::min(n*2,1800);i++){
    if(llama_decode(ctx,batch)!=0)break;
    tok=llama_sampler_sample(sampler,ctx,-1);
    if(llama_vocab_is_eog(vocab,tok)){done=true;break;}
    char piece[512];
    int l=llama_token_to_piece(vocab,tok,piece,sizeof(piece),0,false);
    if(l<0)break;
    out.append(piece,l);
    batch=llama_batch_get_one(&tok,1);
   }
   llama_sampler_free(sampler);
   if(!done)out.clear();
  }
  uint32_t size=out.size();
  fwrite(&size,4,1,stdout);fwrite(out.data(),1,size,stdout);fflush(stdout);
 }
 llama_free(ctx);llama_model_free(model);llama_backend_free();
}
