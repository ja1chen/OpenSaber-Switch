#ifndef SABER_PACK_GUARD_H
#define SABER_PACK_GUARD_H
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stddef.h>
#include <setjmp.h>
#include <sys/types.h>
void pack_wipe(void *, size_t);
void pack_diagnostic_roots(const char *inputs, const char *work);
void pack_path_error(const char *op,const char *path,const char *mode,int error);
_Noreturn void pack_abort(int);
void *pack_malloc(size_t);
void *pack_calloc(size_t,size_t);
void *pack_realloc(void *,size_t);
void pack_free(void *);
FILE *pack_fopen(const char *,const char *);
int pack_fclose(FILE *);
size_t pack_fread(void *,size_t,size_t,FILE *);
size_t pack_fwrite(const void *,size_t,size_t,FILE *);
int pack_fseek(FILE *,long,int);
long pack_ftell(FILE *);
int pack_rename(const char *,const char *);
void pack_progress(void);
void pack_cleanup(void);
int pack_is_clean(void);
extern jmp_buf pack_jump;
extern int pack_error;
extern int (*pack_tick)(void);
#ifdef PACK_VENDOR
#define exit pack_abort
#define malloc pack_malloc
#define calloc pack_calloc
#define realloc pack_realloc
#define free pack_free
#define fopen pack_fopen
#define fclose pack_fclose
#define fread pack_fread
#define fwrite pack_fwrite
#define fseek pack_fseek
#define ftell pack_ftell
#define rename pack_rename
#endif
#endif
