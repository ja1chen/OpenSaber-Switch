#ifndef SABER_PACK_H
#define SABER_PACK_H
#include <stddef.h>
int saber_pack(const char *inputs,const char *fresh_work,unsigned char header[32],int public_test,int (*tick)(void),int (*commit)(int));
void pack_wipe(void *,size_t);
#endif
