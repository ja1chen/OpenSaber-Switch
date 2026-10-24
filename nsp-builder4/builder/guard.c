#include "guard.h"
#include <string.h>
#include <limits.h>
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __SWITCH__
#include <switch.h>
#endif
typedef struct {void *p; size_t n;} Allocation;
static Allocation allocated[32768];
static FILE *opened[128];
static char opened_labels[128][192];
static unsigned char opened_writers[128];
static long opened_extents[128];
static const char *input_root, *work_root;
void pack_diagnostic_roots(const char *inputs,const char *work) {input_root=inputs;work_root=work;}
static void safe_label(char out[192],const char *path) {
    const char *tail=NULL,*label="<unknown>";
    if(work_root && !strncmp(path,work_root,strlen(work_root)) && path[strlen(work_root)]=='/') {label="<work>";tail=path+strlen(work_root);}
    else if(input_root && !strncmp(path,input_root,strlen(input_root)) && path[strlen(input_root)]=='/') {label="<payload>";tail=path+strlen(input_root);}
    snprintf(out,192,"%s",label);
    size_t n=strlen(out);
    if(tail)for(;*tail && n<191;tail++) {unsigned char c=(unsigned char)*tail;out[n++]=((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='/'||c=='.'||c=='_'||c=='-')?c:'?';}
    out[n]=0;
}
static const char *stream_label(FILE *f) {for(size_t i=0;i<128;i++)if(opened[i]==f)return opened_labels[i];return "<unknown>";}
static void io_error(const char *op,const char *label,const char *mode,int saved_errno) {
#ifdef __SWITCH__
    unsigned fs_result=fsdevGetLastResult();
#else
    unsigned fs_result=0;
#endif
    /* Only a bounded app-relative label, known mode, errno and numeric FS result.
     * Never dump buffers, credentials, keys, argv, or arbitrary host paths. */
    const char *m=(mode && (!strcmp(mode,"rb")||!strcmp(mode,"wb")||!strcmp(mode,"rb+")||!strcmp(mode,"r+b")||!strcmp(mode,"wb+")))?mode:"-";
    fprintf(stderr,"I/O failure: %s %s mode=%s errno=%d last_fs_result=%08x\n",op,label,m,saved_errno,fs_result);
}
void pack_path_error(const char *op,const char *path,const char *mode,int error) {char label[192];safe_label(label,path);io_error(op,label,mode,error);}
jmp_buf pack_jump;
int pack_error;
int (*pack_tick)(void);
void pack_wipe(void *p,size_t n) {volatile unsigned char *v=p; while(n--) *v++=0;}
_Noreturn void pack_abort(int reason) {pack_error=reason?reason:1; longjmp(pack_jump,1);}
void pack_progress(void) {if(pack_tick && pack_tick()) pack_abort(90);}
void *pack_malloc(size_t n) {
    if(n>128*1024*1024) pack_abort(20);
    if(!n) n=1;
    for(size_t i=0;i<32768;i++) if(!allocated[i].p) {
        void *p=malloc(n); if(!p) pack_abort(21);
        allocated[i]=(Allocation){p,n}; return p;
    }
    pack_abort(22);
}
void *pack_calloc(size_t n,size_t s) {if(s && n>SIZE_MAX/s) pack_abort(23); void *p=pack_malloc(n*s); memset(p,0,n*s); return p;}
void pack_free(void *p) {if(!p)return; for(size_t i=0;i<32768;i++) if(allocated[i].p==p) {pack_wipe(p,allocated[i].n); free(p); allocated[i]=(Allocation){0}; return;} pack_abort(24);}
void *pack_realloc(void *p,size_t n) {if(!p)return pack_malloc(n); for(size_t i=0;i<32768;i++) if(allocated[i].p==p) {void *q=pack_malloc(n); memcpy(q,p,n<allocated[i].n?n:allocated[i].n); pack_free(p); return q;} pack_abort(24);}
FILE *pack_fopen(const char *path,const char *mode) {
    pack_progress();char label[192];safe_label(label,path);
    int writer=strchr(mode,'+')||strchr(mode,'w')||strchr(mode,'a');
#ifndef __SWITCH__
    /* Explicit host-only model of an exclusive writable handle, not a console test. */
    if(getenv("SABER_PUBLIC_EXCLUSIVE_WRITER")) {
        struct stat target;
        if(!stat(path,&target))for(size_t i=0;i<128;i++)if(opened[i]&&(writer||opened_writers[i])) {
            struct stat held;
            if(!fstat(fileno(opened[i]),&held)&&held.st_dev==target.st_dev&&held.st_ino==target.st_ino) {io_error("open",label,mode,EBUSY);pack_abort(30);}
        }
    }
#endif
    errno=0;FILE *f=fopen(path,mode);if(!f){int e=errno;io_error("open",label,mode,e);pack_abort(30);}
    long extent=0;
    if(writer) {
        struct stat st;
        if(strchr(mode,'a') || fstat(fileno(f),&st) || st.st_size<0 || (uint64_t)st.st_size>LONG_MAX) {fclose(f);pack_abort(62);}
        extent=(long)st.st_size;
    }
    for(size_t i=0;i<128;i++)if(!opened[i]) {opened[i]=f;memcpy(opened_labels[i],label,sizeof(label));
        opened_writers[i]=writer;opened_extents[i]=extent;
        return f;
    }
    fclose(f);pack_abort(31);
}
int pack_fclose(FILE *f) {for(size_t i=0;i<128;i++) if(opened[i]==f){opened[i]=NULL; errno=0;if(fclose(f)){int e=errno;io_error("close",opened_labels[i],NULL,e);pack_abort(32);} return 0;} pack_abort(33);}
size_t pack_fread(void *p,size_t s,size_t n,FILE *f) {pack_progress();errno=0;size_t r=fread(p,s,n,f);if(r!=n){int e=errno;io_error("read",stream_label(f),NULL,e);pack_abort(34);}return r;}
size_t pack_fwrite(const void *p,size_t s,size_t n,FILE *f) {
    pack_progress();
    size_t slot=128;for(size_t i=0;i<128;i++)if(opened[i]==f){slot=i;break;}
    if(slot==128 || !opened_writers[slot] || (s && n>SIZE_MAX/s))pack_abort(62);
    if(!s || !n)return 0;
    long position=pack_ftell(f);size_t bytes=s*n;
    if(bytes>(size_t)LONG_MAX || position>LONG_MAX-(long)bytes)pack_abort(62);
    int reject_hole=position>opened_extents[slot];
#ifndef __SWITCH__
    /* Only this explicit host model disables the production no-hole gate so
     * an old RomFS object can reproduce the previous sparse-write defect. */
    if(getenv("SABER_PUBLIC_POISON_HOLES"))reject_hole=0;
#endif
    if(reject_hole){io_error("unwritten-gap",stream_label(f),NULL,0);pack_abort(62);}
#ifndef __SWITCH__
    /* Test-only filesystem model: unwritten extension bytes contain poison,
     * rather than the automatic zero holes usually supplied by Linux. */
    if(getenv("SABER_PUBLIC_POISON_HOLES")) {
        long pos=ftell(f);if(pos<0 || fseek(f,0,SEEK_END))pack_abort(36);
        long end=ftell(f);if(end<0)pack_abort(37);
        if(pos>end) {
            unsigned char poison[512];memset(poison,0xa5,sizeof(poison));
            long remaining=pos-end;
            while(remaining) {size_t n=(unsigned long)remaining<sizeof(poison)?(size_t)remaining:sizeof(poison);if(fwrite(poison,1,n,f)!=n)pack_abort(35);remaining-=(long)n;}
        }
        if(fseek(f,pos,SEEK_SET))pack_abort(36);
    }
    static unsigned calls;const char *fault=getenv("SABER_PUBLIC_FAIL_WRITE");
    if(fault && ++calls==(unsigned)strtoul(fault,NULL,10))pack_abort(35);
#endif
    errno=0;size_t r=fwrite(p,s,n,f);if(r!=n){int e=errno;io_error("write",stream_label(f),NULL,e);pack_abort(35);}if(position+(long)bytes>opened_extents[slot])opened_extents[slot]=position+(long)bytes;return r;
}
int pack_fseek(FILE *f,long off,int whence) {errno=0;if(fseek(f,off,whence)){int e=errno;io_error("seek",stream_label(f),NULL,e);pack_abort(36);}return 0;}
long pack_ftell(FILE *f) {errno=0;long n=ftell(f);if(n<0){int e=errno;io_error("tell",stream_label(f),NULL,e);pack_abort(37);}return n;}
int pack_rename(const char *a,const char *b) {errno=0;if(rename(a,b)){int e=errno;pack_path_error("rename",a,NULL,e);pack_abort(38);}return 0;}
void pack_cleanup(void) {
    for(size_t i=0;i<128;i++) if(opened[i]) {fclose(opened[i]);opened[i]=NULL;}
    for(size_t i=0;i<32768;i++) if(allocated[i].p) {pack_wipe(allocated[i].p,allocated[i].n);free(allocated[i].p);allocated[i]=(Allocation){0};}
}
int pack_is_clean(void) {for(size_t i=0;i<128;i++)if(opened[i])return 0;for(size_t i=0;i<32768;i++)if(allocated[i].p)return 0;return 1;}
