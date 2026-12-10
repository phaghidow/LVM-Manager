#ifndef LM_MANAGER_H
#define LM_MANAGER_H
#include <pthread.h>
#include <signal.h>
#include <stddef.h>
typedef struct { pthread_mutex_t mutex; pthread_cond_t condition; size_t active_files; int stopping; char mount_point[512]; char history_file[512]; } manager_t;
extern volatile sig_atomic_t lm_signal_received;
int manager_wait_seconds(manager_t *manager, unsigned int seconds);
void manager_request_stop(manager_t *manager);
#endif
