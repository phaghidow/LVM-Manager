#include "history.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
int history_initialize(const char *p){FILE *f;pthread_mutex_lock(&lock);f=fopen(p,"a+");if(!f){pthread_mutex_unlock(&lock);return -1;}if(ftell(f)==0)fputs("timestamp,operation,filename,size_mb\\n",f);fclose(f);pthread_mutex_unlock(&lock);return 0;}
int history_append(const char *p,const char *op,const char *name,unsigned int mb){FILE *f;int r=0;pthread_mutex_lock(&lock);f=fopen(p,"a");if(!f)r=-1;else{if(fprintf(f,"%lld,%s,%s,%u\\n",(long long)time(NULL),op,name,mb)<0)r=-1;if(fclose(f)!=0)r=-1;}pthread_mutex_unlock(&lock);return r;}
double history_rate_per_minute(const char *p,const char *wanted){FILE *f;char line[1024],op[32],name[512];long long ts;unsigned int mb,count=0;time_t now=time(NULL);pthread_mutex_lock(&lock);f=fopen(p,"r");if(!f){pthread_mutex_unlock(&lock);return 0;}fgets(line,sizeof line,f);while(fgets(line,sizeof line,f))if(sscanf(line,"%lld,%31[^,],%511[^,],%u",&ts,op,name,&mb)==4&&strcmp(op,wanted)==0&&ts<=(long long)now&&(long long)now-ts<=60)count++;fclose(f);pthread_mutex_unlock(&lock);return (double)count;}
