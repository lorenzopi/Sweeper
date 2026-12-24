#include "bridge.h"
#include <sys/stat.h>
#include <fts.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
typedef struct { FTS *tree; FTSENT *ent; void *owner; Report report; Progress progress; } Cursor;
#define C ((Cursor *)(uintptr_t)h)
int aut_step(uint64_t h){
    errno=0;
    FTSENT *e=C->ent=fts_read(C->tree);
    if(!e){ if(errno) C->report(C->owner,"Traversal interrupted",0,-1); return 0; }
    switch(e->fts_info){
        case FTS_D: if(!strcmp(e->fts_name,"worktrees") && e->fts_level>0 && !strcmp(e->fts_parent->fts_name,".git")) C->report(C->owner,e->fts_path,0,-3); return 1;
        case FTS_DP: return 2;
        case FTS_DNR: case FTS_ERR: case FTS_NS: case FTS_DC:
            C->report(C->owner,e->fts_path,0,-1); return -1;
        default: return 3;
    }
}
uint64_t aut_depth(uint64_t h){return C->ent->fts_level;}
uint64_t aut_allocated(uint64_t h){
    struct stat *s=C->ent->fts_statp;
    if(S_ISREG(s->st_mode)&&s->st_nlink>1)
        if(!C->report(C->owner,C->ent->fts_path,s->st_ino,-2)) return 0;
    return s->st_blocks*512ULL;
}
void aut_record(uint64_t h,uint64_t size,int kind){
    C->report(C->owner,C->ent->fts_path,size,kind);
}
int aut_progress(uint64_t h,uint64_t count,uint64_t size){return C->progress(C->owner,count,size);}
uint64_t traverse(const char *path,void *owner,Report report,Progress progress){
    char *paths[]={strdup(path),NULL};
    Cursor c={fts_open(paths,FTS_PHYSICAL|FTS_NOCHDIR|FTS_XDEV,NULL),NULL,owner,report,progress};
    uint64_t result=0;
    if(c.tree){
        blood_thread_enter();
        result=aut_scan((uintptr_t)&c);
        if(blood_last_trap_code()) report(owner,blood_last_trap_msg(),0,-1);
        blood_thread_leave();
        fts_close(c.tree);
    }else report(owner,path,0,-1);
    free(paths[0]);
    return result;
}

#include <sys/attr.h>
#include <unistd.h>
// Request only exclusive extents. Unknown is distinct from zero.
static int64_t exclusive(const char *path){
    struct attrlist a={.bitmapcount=ATTR_BIT_MAP_COUNT,.commonattr=ATTR_CMN_RETURNED_ATTRS,.forkattr=ATTR_CMNEXT_PRIVATESIZE};
    struct __attribute__((packed)) {uint32_t length;attribute_set_t returned;int64_t bytes;} out={0};
    if(getattrlist(path,&a,&out,sizeof out,FSOPT_ATTR_CMN_EXTENDED|FSOPT_NOFOLLOW)
       ||out.length<sizeof out||!(out.returned.forkattr&ATTR_CMNEXT_PRIVATESIZE))return -1;
    return out.bytes;
}
int inspect_tree(const char *root,void *obj,Visit visit,int wantPrivate){
    char *paths[]={strdup(root),NULL};
    FTS *f=fts_open(paths,FTS_PHYSICAL|FTS_NOCHDIR|FTS_XDEV,NULL);
    int errors=0;
    if(!f){free(paths[0]);return 1;}
    for(;;){
        errno=0;
        FTSENT *e=fts_read(f);
        if(!e){if(errno)errors++;break;}
        if(e->fts_info==FTS_ERR||e->fts_info==FTS_NS||e->fts_info==FTS_DNR){errors++;continue;}
        if(e->fts_info!=FTS_F) continue;
        struct stat *s=e->fts_statp;
        if(s->st_nlink>1||s->st_size==0)continue;
        if(s->st_flags&SF_DATALESS){errors++;continue;}
        int64_t priv=wantPrivate?exclusive(e->fts_path):-1;
        if(!visit(obj,e->fts_path,s->st_size,s->st_blocks*512ULL,priv,0))break;
    }
    fts_close(f);free(paths[0]);return errors;
}
