#include "creator.h"
#include "config.h"
#include "history.h"
#include "poisson.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
void *creator_thread(void *arg){manager_t *m=arg;for(;;){double r=history_rate_per_minute(m->history_file,"CREATE");unsigned int wait=poisson_delay_seconds(r>0?r:config_initial_create_rate());if(manager_wait_seconds(m,wait))break;pthread_mutex_lock(&m->mutex);int full=m->stopping||m->active_files>=LM_MAX_FILES;pthread_mutex_unlock(&m->mutex);if(full)continue;unsigned int mb=LM_MIN_FILE_MB+(unsigned int)(rand()%(LM_MAX_FILE_MB-LM_MIN_FILE_MB+1));char name[128],path[640];snprintf(name,sizeof name,"lvm_file_%ld_%u.dat",(long)time(NULL),(unsigned int)rand());snprintf(path,sizeof path,"%s/%s",m->mount_point,name);int fd=open(path,O_CREAT|O_EXCL|O_WRONLY,0644);if(fd<0){perror("open fichier");continue;}int e=posix_fallocate(fd,0,(off_t)mb*1024*1024);if(e){fprintf(stderr,"posix_fallocate: %d\\n",e);close(fd);unlink(path);continue;}if(close(fd)){perror("close");unlink(path);continue;}pthread_mutex_lock(&m->mutex);m->active_files++;size_t active=m->active_files;pthread_cond_broadcast(&m->condition);pthread_mutex_unlock(&m->mutex);if(history_append(m->history_file,"CREATE",name,mb))perror("historique");printf("[CREATE] %s (%u Mo), actifs=%zu\\n",name,mb,active);fflush(stdout);}return NULL;}
