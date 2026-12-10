#include "deleter.h"
#include "config.h"
#include "history.h"
#include "poisson.h"
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
void *deleter_thread(void *arg){manager_t *m=arg;for(;;){double r=history_rate_per_minute(m->history_file,"DELETE");unsigned int wait=poisson_delay_seconds(r>0?r:config_initial_delete_rate());if(manager_wait_seconds(m,wait))break;pthread_mutex_lock(&m->mutex);int stop=m->stopping;pthread_mutex_unlock(&m->mutex);if(stop)break;DIR *d=opendir(m->mount_point);struct dirent *ent;char *names[LM_MAX_FILES];size_t n=0;if(!d){perror("opendir");continue;}while((ent=readdir(d))&&n<LM_MAX_FILES)if(strncmp(ent->d_name,"lvm_file_",9)==0){names[n]=strdup(ent->d_name);if(names[n])n++;}closedir(d);if(!n)continue;size_t pick=(size_t)rand()%n;char path[640];snprintf(path,sizeof path,"%s/%s",m->mount_point,names[pick]);if(unlink(path)==0){history_append(m->history_file,"DELETE",names[pick],0);pthread_mutex_lock(&m->mutex);if(m->active_files)m->active_files--;size_t active=m->active_files;pthread_cond_broadcast(&m->condition);pthread_mutex_unlock(&m->mutex);printf("[DELETE] %s, actifs=%zu\\n",names[pick],active);fflush(stdout);}for(size_t i=0;i<n;i++)free(names[i]);}return NULL;}
