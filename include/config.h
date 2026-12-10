#ifndef LM_CONFIG_H
#define LM_CONFIG_H
#define LM_DEFAULT_MOUNT_POINT "/mnt/lvm-manager"
#define LM_DEFAULT_HISTORY_FILE "logs/history.csv"
#define LM_MAX_FILES 100
#define LM_MIN_FILE_MB 10
#define LM_MAX_FILE_MB 100
#define LM_DEFAULT_CREATE_RATE 2.0
#define LM_DEFAULT_DELETE_RATE 1.0
int config_prepare_directories(void);
const char *config_mount_point(void);
const char *config_history_file(void);
double config_initial_create_rate(void);
double config_initial_delete_rate(void);
#endif
