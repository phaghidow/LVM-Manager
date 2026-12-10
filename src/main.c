#include "config.h"
#include "creator.h"
#include "deleter.h"
#include "history.h"
#include "manager.h"
#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
volatile sig_atomic_t lm_signal_received=0;
static void on_signal(int s){(void)s;lm_signal_received=1;}
int manager_wait_seconds(manager_t *m,unsigned int sec){struct timespec t;clock_gettime(CLOCK_REALTIME,&t);t.tv_sec+=(time_t)sec;pthread_mutex_lock(&m->mutex);while(!m->stopping&&!lm_signal_received){int e=pthread_cond_timedwait(&m->condition,&m->mutex,&t);if(e==ETIMEDOUT)break;}int stop=m->stopping||lm_signal_received;pthread_mutex_unlock(&m->mutex);return stop?-1:0;}
void manager_request_stop(manager_t *m){pthread_mutex_lock(&m->mutex);m->stopping=1;pthread_cond_broadcast(&m->condition);pthread_mutex_unlock(&m->mutex);}
static size_t count_files(const char *p){DIR *d=opendir(p);struct dirent *e;size_t n=0;if(!d)return 0;while((e=readdir(d)))if(strncmp(e->d_name,"lvm_file_",9)==0)n++;closedir(d);return n;}
int main(void){manager_t m;pthread_t c,d;int cs=0,ds=0;struct stat st;srand((unsigned int)time(NULL));if(config_prepare_directories())return EXIT_FAILURE;memset(&m,0,sizeof m);snprintf(m.mount_point,sizeof m.mount_point,"%s",config_mount_point());snprintf(m.history_file,sizeof m.history_file,"%s",config_history_file());if(stat(m.mount_point,&st)||!S_ISDIR(st.st_mode)||access(m.mount_point,W_OK)){fprintf(stderr,"Répertoire absent ou non accessible en écriture : %s\\n",m.mount_point);return EXIT_FAILURE;}if(history_initialize(m.history_file)){perror("history");return EXIT_FAILURE;}if(pthread_mutex_init(&m.mutex,NULL))return EXIT_FAILURE;if(pthread_cond_init(&m.condition,NULL)){pthread_mutex_destroy(&m.mutex);return EXIT_FAILURE;}m.active_files=count_files(m.mount_point);if(m.active_files>LM_MAX_FILES)m.active_files=LM_MAX_FILES;struct sigaction sa;memset(&sa,0,sizeof sa);sa.sa_handler=on_signal;sigemptyset(&sa.sa_mask);sigaction(SIGINT,&sa,NULL);sigaction(SIGTERM,&sa,NULL);printf("LVM Manager actif sur %s (%zu fichiers détectés). Ctrl+C pour arrêter.\\n",m.mount_point,m.active_files);if(pthread_create(&c,NULL,creator_thread,&m)==0)cs=1;else perror("pthread_create creator");if(cs&&pthread_create(&d,NULL,deleter_thread,&m)==0)ds=1;else if(cs)perror("pthread_create deleter");if(!cs||!ds)manager_request_stop(&m);if(cs)pthread_join(c,NULL);if(ds)pthread_join(d,NULL);manager_request_stop(&m);pthread_cond_destroy(&m.condition);pthread_mutex_destroy(&m.mutex);puts("Arrêt terminé; les fichiers restants sont conservés.");return cs&&ds?EXIT_SUCCESS:EXIT_FAILURE;}
