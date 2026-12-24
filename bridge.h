#include "engine.h"
typedef int (*Report)(void *,const char *,uint64_t,int);
typedef int (*Progress)(void *,uint64_t,uint64_t);
uint64_t traverse(const char *,void *,Report,Progress);
typedef int (*Visit)(void*,const char*,uint64_t,uint64_t,int64_t,int);
int inspect_tree(const char*,void*,Visit,int);
