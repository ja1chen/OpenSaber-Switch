#include "guard.h"
#include <string.h>
#include <sys/stat.h>
#include <limits.h>
int main(int argc,char **argv) {
 if(argc!=3)return 2;const char *test=argv[1],*path=argv[2];
 FILE *seed=fopen(path,"wb");if(!seed)return 3;fwrite("0123456789abcdef",1,16,seed);fclose(seed);
 int expected=(!strcmp(test,"rbplus-hole")||!strcmp(test,"wb-hole")||!strcmp(test,"readonly-write")||!strcmp(test,"overflow"))?62:0;
 long size_expected=!strcmp(test,"wb-hole")?3:16;
 if(!strcmp(test,"explicit-zero"))size_expected=32;
 pack_error=0;
 if(!setjmp(pack_jump)) {
  FILE *f=pack_fopen(path,!strcmp(test,"readonly-seek")||!strcmp(test,"readonly-write")?"rb":!strcmp(test,"wb-hole")||!strcmp(test,"explicit-zero")?"wb":"rb+");
  if(!strcmp(test,"readonly-seek")){pack_fseek(f,100,SEEK_SET);if(pack_ftell(f)!=100)return 4;}
  else if(!strcmp(test,"rbplus-overwrite")){pack_fseek(f,2,SEEK_SET);pack_fwrite("XX",1,2,f);pack_fseek(f,0,SEEK_END);if(pack_ftell(f)!=16)return 5;}
  else if(!strcmp(test,"rbplus-hole")){pack_fseek(f,32,SEEK_SET);pack_fwrite("X",1,1,f);}
  else if(!strcmp(test,"wb-hole")){pack_fwrite("abc",1,3,f);pack_fseek(f,16,SEEK_SET);pack_fwrite("X",1,1,f);}
  else if(!strcmp(test,"readonly-write")){pack_fwrite("X",1,1,f);}
  else if(!strcmp(test,"overflow")){pack_fwrite("X",SIZE_MAX,2,f);}
  else if(!strcmp(test,"explicit-zero")){unsigned char zero[32]={0};pack_fwrite(zero,1,32,f);}
  else return 6;
  pack_fclose(f);
 }
 pack_cleanup();struct stat st;if(stat(path,&st)||st.st_size!=size_expected||pack_error!=expected||!pack_is_clean())return 7;
 /* Reused tracking slots must receive the real current size. */
 if(!setjmp(pack_jump)){FILE *f=pack_fopen(path,"rb+");pack_fseek(f,0,SEEK_SET);pack_fwrite("Z",1,1,f);pack_fclose(f);}else return 8;
 pack_cleanup();printf("PASS %s expected_error=%d size=%ld\n",test,expected,size_expected);return 0;
}
