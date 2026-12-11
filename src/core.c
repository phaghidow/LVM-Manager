#include "lvm_manager.h"

#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

int config_prepare_directories(void)
{
    struct stat st;
    if (mkdir("logs", 0755) == 0) return 0;
    if (errno != EEXIST || stat("logs", &st) != 0 || !S_ISDIR(st.st_mode)) return -1;
    return 0;
}

int config_load_mount_points(manager_t *manager)
{
    const char *value = getenv("LM_MOUNT_POINTS");
    char buffer[LM_MOUNT_COUNT * 512];
    char *save = NULL, *token;

    if (!value || !*value) value = LM_DEFAULT_MOUNT_POINTS;
    if (strlen(value) >= sizeof buffer) return -1;
    strcpy(buffer, value);

    for (token = strtok_r(buffer, ":", &save); token;
         token = strtok_r(NULL, ":", &save)) {
        size_t n = strlen(token);
        if (n == 0 || n >= sizeof manager->mount_points[0] ||
            manager->mount_count >= LM_MOUNT_COUNT) return -1;
        strcpy(manager->mount_points[manager->mount_count++], token);
    }
    return manager->mount_count >= 1 && manager->mount_count <= LM_MOUNT_COUNT ? 0 : -1;
}

const char *config_history_file(void)
{
    const char *value = getenv("LM_HISTORY_FILE");
    return value && *value ? value : LM_DEFAULT_HISTORY_FILE;
}

static double config_rate(const char *name, double fallback)
{
    const char *value = getenv(name);
    char *end = NULL;
    double rate;
    if (!value || !*value) return fallback;
    rate = strtod(value, &end);
    if (end == value || *end != '\0' || !isfinite(rate) ||
        rate < 0.01 || rate > 10000.0) return fallback;
    return rate;
}

double config_initial_create_rate(void) { return config_rate("LM_CREATE_RATE", LM_DEFAULT_CREATE_RATE); }
double config_initial_delete_rate(void) { return config_rate("LM_DELETE_RATE", LM_DEFAULT_DELETE_RATE); }

static unsigned int config_file_size(const char *name, unsigned int fallback)
{
    const char *value = getenv(name);
    char *end = NULL;
    unsigned long size;
    if (!value || !*value) return fallback;
    size = strtoul(value, &end, 10);
    if (end == value || *end != '\0' || size < LM_MIN_FILE_MB || size > LM_MAX_FILE_MB)
        return fallback;
    return (unsigned int)size;
}

unsigned int config_file_min_mb(void)
{
    unsigned int a = config_file_size("LM_FILE_MIN_MB", 40);
    unsigned int b = config_file_size("LM_FILE_MAX_MB", 60);
    return a <= b ? a : 40;
}
unsigned int config_file_max_mb(void)
{
    unsigned int a = config_file_size("LM_FILE_MIN_MB", 40);
    unsigned int b = config_file_size("LM_FILE_MAX_MB", 60);
    return b >= a ? b : 60;
}

unsigned int config_max_files(void)
{
    const char *value = getenv("LM_MAX_FILES");
    char *end = NULL;
    unsigned long count;
    if (!value || !*value) return LM_HARD_MAX_FILES;
    count = strtoul(value, &end, 10);
    if (end == value || *end != '\0' || count == 0 || count > LM_HARD_MAX_FILES)
        return LM_HARD_MAX_FILES;
    return (unsigned int)count;
}

/* Keep at least this much free space on every managed filesystem. */
unsigned int config_min_free_mb(void)
{
    const char *value = getenv("LM_MIN_FREE_MB");
    char *end = NULL;
    unsigned long size;
    if (!value || !*value) return LM_DEFAULT_MIN_FREE_MB;
    size = strtoul(value, &end, 10);
    if (end == value || *end != '\0' || size < 512UL || size > 1048576UL)
        return LM_DEFAULT_MIN_FREE_MB;
    return (unsigned int)size;
}

/* Exponential inter-arrival time: lambda events/minute => mean 60/lambda seconds. */
unsigned int poisson_delay_milliseconds(double lambda, unsigned int *seed)
{
    double u, delay;
    if (lambda <= 0.0 || !seed) return 60000U;
    u = ((double)rand_r(seed) + 1.0) / ((double)RAND_MAX + 2.0);
    delay = -log(u) * 60000.0 / lambda;
    if (!isfinite(delay) || delay > 3600000.0) return 3600000U;
    if (delay < 50.0) return 50U;
    return (unsigned int)delay;
}

static pthread_mutex_t history_mutex = PTHREAD_MUTEX_INITIALIZER;

int history_initialize(const char *path)
{
    FILE *f;
    long length;
    pthread_mutex_lock(&history_mutex);
    f = fopen(path, "a+");
    if (!f) { pthread_mutex_unlock(&history_mutex); return -1; }
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); pthread_mutex_unlock(&history_mutex); return -1; }
    length = ftell(f);
    if (length == 0) (void)fputs("timestamp,operation,filename,size_mb,mount_point\n", f);
    if (fclose(f) != 0) { pthread_mutex_unlock(&history_mutex); return -1; }
    pthread_mutex_unlock(&history_mutex);
    return 0;
}

int history_append(const char *path, const char *operation,
                   const char *filename, unsigned int size_mb, const char *mount_point)
{
    FILE *f;
    int result = 0;
    pthread_mutex_lock(&history_mutex);
    f = fopen(path, "a");
    if (!f) { pthread_mutex_unlock(&history_mutex); return -1; }
    if (fprintf(f, "%lld,%s,%s,%u,%s\n", (long long)time(NULL),
                operation, filename, size_mb, mount_point ? mount_point : "") < 0) result = -1;
    if (fclose(f) != 0) result = -1;
    pthread_mutex_unlock(&history_mutex);
    return result;
}
