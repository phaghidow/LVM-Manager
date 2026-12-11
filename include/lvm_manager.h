#ifndef LVM_MANAGER_H
#define LVM_MANAGER_H

#include <pthread.h>
#include <stddef.h>

#define LM_MOUNT_COUNT 3U
#define LM_DEFAULT_MOUNT_POINTS "/mnt/lv1:/mnt/lv2:/mnt/lv3"
#define LM_DEFAULT_HISTORY_FILE "logs/history.csv"
#define LM_HARD_MAX_FILES 100U
#define LM_MIN_FILE_MB 10U
#define LM_MAX_FILE_MB 100U
#define LM_DEFAULT_CREATE_RATE 18.0
#define LM_DEFAULT_DELETE_RATE 1.0

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    size_t active_files;
    int stopping;
    size_t mount_count;
    char mount_points[LM_MOUNT_COUNT][512];
    char history_file[512];
} manager_t;

/* Configuration */
int config_prepare_directories(void);
int config_load_mount_points(manager_t *manager);
const char *config_history_file(void);
unsigned int config_max_files(void);
unsigned int config_file_min_mb(void);
unsigned int config_file_max_mb(void);
double config_initial_create_rate(void);
double config_initial_delete_rate(void);

/* Poisson timing and CSV history */
unsigned int poisson_delay_milliseconds(double lambda_per_minute, unsigned int *seed);
int history_initialize(const char *path);
int history_append(const char *path, const char *operation,
                   const char *filename, unsigned int size_mb);

/* Shared manager state and workers */
int manager_wait_milliseconds(manager_t *manager, unsigned int milliseconds);
void manager_request_stop(manager_t *manager);
void *creator_thread(void *argument);
void *deleter_thread(void *argument);

#endif
