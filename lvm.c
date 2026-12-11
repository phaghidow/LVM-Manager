#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/statvfs.h>

#define MAX_CAPACITY 100
#define LOG_PATH "logs/history.log"
typedef enum { FREE_SLOT, CREATING, ACTIVE, DELETING } state_t;
typedef struct { char path[1024]; state_t state; size_t bytes; } file_t;

static file_t files[MAX_CAPACITY];
static size_t limit_files=100, active_files=0, min_mb=10, max_mb=100;
static char target_dir[768];
static double create_rate=0.15, delete_rate=0.12;
static pthread_mutex_t mutex=PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cond=PTHREAD_COND_INITIALIZER;
static int stopping=0;
static unsigned long serial=0;

static double uniform01(unsigned int *seed) {
    return ((double)rand_r(seed)+1.0)/((double)RAND_MAX+2.0);
}
static double poisson_seconds(double lambda, unsigned int *seed) {
    double t=-log(uniform01(seed))/lambda;
    if(t>30.0)t=30.0;
    if(t<0.05)t=0.05;
    return t;
}
static int wait_poisson(double lambda,unsigned int *seed) {
    double d=poisson_seconds(lambda,seed);
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME,&ts);
    ts.tv_sec+=(time_t)d;
    ts.tv_nsec+=(long)((d-(time_t)d)*1e9);
    if(ts.tv_nsec>=1000000000L){ts.tv_sec++;ts.tv_nsec-=1000000000L;}
    pthread_mutex_lock(&mutex);
    while(!stopping) {
        int rc=pthread_cond_timedwait(&cond,&mutex,&ts);
        if(rc==ETIMEDOUT)break;
    }
    int stop=stopping;
    pthread_mutex_unlock(&mutex);
    return stop?-1:0;
}
static void log_event(const char *event,const char *path,size_t bytes) {
    FILE *f=fopen(LOG_PATH,"a");
    if(f) {
        time_t now=time(NULL); struct tm tmv; char stamp[32];
        localtime_r(&now,&tmv); strftime(stamp,sizeof stamp,"%F %T",&tmv);
        fprintf(f,"%s | %s | %s | %zu bytes | actifs=%zu\n",stamp,event,path,bytes,active_files);
        fclose(f);
    }
}
static void print_event(const char *event,const char *path,size_t bytes) {
    pthread_mutex_lock(&mutex);
    printf("[%s] %-48s | %zu Mio | actifs %zu/%zu\n",event,path,bytes/1048576,active_files,limit_files);
    log_event(event,path,bytes);
    pthread_mutex_unlock(&mutex);
}
static int write_file(const char *path,size_t bytes) {
    unsigned char buf[1024*1024]; memset(buf,0xA5,sizeof buf);
    FILE *f=fopen(path,"wb"); if(!f)return -1;
    size_t left=bytes;
    while(left) {
        size_t n=left<sizeof buf?left:sizeof buf;
        if(fwrite(buf,1,n,f)!=n){fclose(f);unlink(path);return -1;}
        left-=n;
    }
    if(fclose(f)!=0){unlink(path);return -1;}
    return 0;
}
static int reserve_slot(void) {
    int idx=-1;
    pthread_mutex_lock(&mutex);
    while(!stopping) {
        if(active_files<limit_files) {
            for(size_t i=0;i<limit_files;i++)if(files[i].state==FREE_SLOT) {
                files[i].state=CREATING; active_files++; idx=(int)i; break;
            }
        }
        if(idx>=0)break;
        pthread_cond_wait(&cond,&mutex);
    }
    pthread_mutex_unlock(&mutex);
    return idx;
}
static void *creator(void *unused) {
    (void)unused;
    unsigned int seed=(unsigned int)time(NULL)^(unsigned int)getpid()^0x13579BDFu;
    while(wait_poisson(create_rate,&seed)==0) {
        int idx=reserve_slot(); if(idx<0)break;
        struct statvfs sv;
        if(statvfs(target_dir,&sv)!=0) {
            pthread_mutex_lock(&mutex);files[idx].state=FREE_SLOT;active_files--;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);continue;
        }
        unsigned long long free_b=(unsigned long long)sv.f_bavail*sv.f_frsize;
        size_t mb=min_mb+(size_t)(rand_r(&seed)%(max_mb-min_mb+1));
        size_t bytes=mb*1048576ULL;
        if(free_b<bytes+16ULL*1048576) {
            pthread_mutex_lock(&mutex);files[idx].state=FREE_SLOT;active_files--;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
            puts("[WAIT] Espace libre insuffisant.");continue;
        }
        pthread_mutex_lock(&mutex);unsigned long id=++serial;pthread_mutex_unlock(&mutex);
        char path[1024];snprintf(path,sizeof path,"%s/lvm_file_%ld_%lu.dat",target_dir,(long)getpid(),id);
        if(write_file(path,bytes)==0) {
            pthread_mutex_lock(&mutex);
            snprintf(files[idx].path,sizeof files[idx].path,"%s",path);
            files[idx].bytes=bytes;files[idx].state=ACTIVE;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
            print_event("CREATE",path,bytes);
        } else {
            pthread_mutex_lock(&mutex);files[idx].state=FREE_SLOT;active_files--;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
            fprintf(stderr,"[ERROR] Ecriture impossible: %s (%s)\n",path,strerror(errno));
        }
    }
    return NULL;
}
static void *deleter(void *unused) {
    (void)unused;
    unsigned int seed=(unsigned int)time(NULL)^(unsigned int)getpid()^0x2468ACE0u;
    while(wait_poisson(delete_rate,&seed)==0) {
        pthread_mutex_lock(&mutex);
        size_t count=0;
        for(size_t i=0;i<limit_files;i++)if(files[i].state==ACTIVE)count++;
        if(!count){pthread_mutex_unlock(&mutex);continue;}
        size_t pick=(size_t)(rand_r(&seed)%count);int idx=-1;
        for(size_t i=0;i<limit_files;i++)if(files[i].state==ACTIVE) {
            if(pick--==0){idx=(int)i;files[i].state=DELETING;break;}
        }
        char path[1024];size_t bytes=files[idx].bytes;
        snprintf(path,sizeof path,"%s",files[idx].path);
        pthread_mutex_unlock(&mutex);
        if(unlink(path)==0) {
            pthread_mutex_lock(&mutex);files[idx].state=FREE_SLOT;
            files[idx].path[0]='\0';files[idx].bytes=0;active_files--;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
            print_event("DELETE",path,bytes);
        } else {
            pthread_mutex_lock(&mutex);files[idx].state=ACTIVE;
            pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
            fprintf(stderr,"[ERROR] Suppression impossible: %s\n",path);
        }
    }
    return NULL;
}
static size_t env_size(const char *key,size_t fallback) {
    const char *s=getenv(key);if(!s||!*s)return fallback;
    char *end=NULL;unsigned long v=strtoul(s,&end,10);
    return end&&!*end&&v>0?(size_t)v:fallback;
}
static double env_rate(const char *key,double fallback) {
    const char *s=getenv(key);if(!s||!*s)return fallback;
    char *end=NULL;double v=strtod(s,&end);
    return end&&!*end&&v>0?v:fallback;
}
int main(int argc,char **argv) {
    if(argc!=2){fprintf(stderr,"Usage: %s <repertoire_monte>\n",argv[0]);return 1;}
    if(strlen(argv[1])>=sizeof target_dir)return 1;
    snprintf(target_dir,sizeof target_dir,"%s",argv[1]);
    struct stat st;
    if(stat(target_dir,&st)||!S_ISDIR(st.st_mode)){fprintf(stderr,"Repertoire invalide: %s\n",target_dir);return 1;}
    min_mb=env_size("MIN_MB",10);max_mb=env_size("MAX_MB",100);
    limit_files=env_size("MAX_FILES",100);
    create_rate=env_rate("CREATE_RATE",0.15);delete_rate=env_rate("DELETE_RATE",0.12);
    if(max_mb<min_mb||limit_files>MAX_CAPACITY){fprintf(stderr,"Config invalide: MAX_MB>=MIN_MB et MAX_FILES<=100\n");return 1;}
    mkdir("logs",0755);setvbuf(stdout,NULL,_IOLBF,0);
    printf("=== Generateur LVM | 2 threads POSIX + loi de Poisson ===\n");
    printf("Dossier: %s | taille: %zu-%zu Mio | limite: %zu fichiers\n",target_dir,min_mb,max_mb,limit_files);
    printf("Lambda creation=%.3f/s | suppression=%.3f/s | Ctrl+C pour arreter\n",create_rate,delete_rate);
    sigset_t set;sigemptyset(&set);sigaddset(&set,SIGINT);sigaddset(&set,SIGTERM);
    pthread_sigmask(SIG_BLOCK,&set,NULL);
    pthread_t tc,td;
    if(pthread_create(&tc,NULL,creator,NULL)!=0){perror("pthread_create");return 1;}
    if(pthread_create(&td,NULL,deleter,NULL)!=0){
        pthread_mutex_lock(&mutex);stopping=1;pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
        pthread_join(tc,NULL);perror("pthread_create");return 1;
    }
    int sig;sigwait(&set,&sig);
    pthread_mutex_lock(&mutex);stopping=1;pthread_cond_broadcast(&cond);pthread_mutex_unlock(&mutex);
    pthread_join(tc,NULL);pthread_join(td,NULL);
    puts("[STOP] Arret propre du generateur.");
    return 0;
}
