#include "lvm_manager.h"
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
int config_prepare_directories(void){struct stat st;if(mkdir("logs",0755)==0)return 0;if(errno!=EEXIST||stat("logs",&st)!=0||!S_ISDIR(st.st_mode))return -1;return 0;}
int config_load_mount_points(manager_t*m){const char*v=getenv("LM_MOUNT_POINTS");char buf[LM_MOUNT_COUNT*512],*save=NULL,*t;if(!v||!*v)v=LM_DEFAULT_MOUNT_POINTS;if(strlen(v)>=sizeof buf)return -1;strcpy(buf,v);for(t=strtok_r(buf,":",&save);t;t=strtok_r(NULL,":",&save)){size_t n=strlen(t);if(!n||n>=sizeof m->mount_points[0]||m->mount_count>=LM_MOUNT_COUNT)return -1;strcpy(m->mount_points[m->mount_count++],t);}return m->mount_count>=1&&m->mount_count<=LM_MOUNT_COUNT?0:-1;}
const char*config_history_file(void){const char*v=getenv("LM_HISTORY_FILE");return v&&*v?v:LM_DEFAULT_HISTORY_FILE;}
static double config_rate(const char*n,double d){const char*v=getenv(n);char*e=NULL;double r;if(!v||!*v)return d;r=strtod(v,&e);if(e==v||*e||!isfinite(r)||r<0.01||r>10000.0)return d;return r;}
double config_initial_create_rate(void){return config_rate("LM_CREATE_RATE",LM_DEFAULT_CREATE_RATE);}
double config_initial_delete_rate(void){return config_rate("LM_DELETE_RATE",LM_DEFAULT_DELETE_RATE);}
static unsigned int config_file_size(const char*n,unsigned int d){const char*v=getenv(n);char*e=NULL;unsigned long s;if(!v||!*v)return d;s=strtoul(v,&e,10);if(e==v||*e||s<LM_MIN_FILE_MB||s>LM_MAX_FILE_MB)return d;return (unsigned int)s;}
unsigned int config_file_min_mb(void){unsigned int a=config_file_size("LM_FILE_MIN_MB",100),b=config_file_size("LM_FILE_MAX_MB",128);return a<=b?a:100;}
unsigned int config_file_max_mb(void){unsigned int a=config_file_size("LM_FILE_MIN_MB",100),b=config_file_size("LM_FILE_MAX_MB",128);return b>=a?b:128;}
unsigned int config_max_files(void){const char*v=getenv("LM_MAX_FILES");char*e=NULL;unsigned long n;if(!v||!*v)return LM_HARD_MAX_FILES;n=strtoul(v,&e,10);if(e==v||*e||n==0||n>LM_HARD_MAX_FILES)return LM_HARD_MAX_FILES;return (unsigned int)n;}
unsigned int poisson_delay_milliseconds(double l,unsigned int*s){double u,d;if(l<=0||!s)return 60000U;u=((double)rand_r(s)+1.0)/((double)RAND_MAX+2.0);d=-log(u)*60000.0/l;if(!isfinite(d)||d>3600000.0)return 3600000U;if(d<50.0)return 50U;return (unsigned int)d;}
static pthread_mutex_t history_mutex=PTHREAD_MUTEX_INITIALIZER;
int history_initialize(const char*p){FILE*f;long n;pthread_mutex_lock(&history_mutex);f=fopen(p,"a+");if(!f){pthread_mutex_unlock(&history_mutex);return -1;}if(fseek(f,0,SEEK_END)!=0){fclose(f);pthread_mutex_unlock(&history_mutex);return -1;}n=ftell(f);if(n==0)(void)fputs("timestamp,operation,filename,size_mb,mount_point\n",f);if(fclose(f)!=0){pthread_mutex_unlock(&history_mutex);return -1;}pthread_mutex_unlock(&history_mutex);return 0;}
int history_append(const char*p,const char*op,const char*name,unsigned int size,const char*mnt){FILE*f;int r=0;pthread_mutex_lock(&history_mutex);f=fopen(p,"a");if(!f){pthread_mutex_unlock(&history_mutex);return -1;}if(fprintf(f,"%lld,%s,%s,%u,%s\n",(long long)time(NULL),op,name,size,mnt?mnt:"")<0)r=-1;if(fclose(f)!=0)r=-1;pthread_mutex_unlock(&history_mutex);return r;}
