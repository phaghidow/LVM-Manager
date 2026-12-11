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

    if (mkdir("logs", 0755) == 0)
        return 0;
    if (errno != EEXIST || stat("logs", &st) != 0 || !S_ISDIR(st.st_mode))
        return -1;
    return 0;
}

const char *config_mount_point(void)
{
    const char *value = getenv("LM_MOUNT_POINT");
    return value && *value ? value : LM_DEFAULT_MOUNT_POINT;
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

    if (!value || !*value)
        return fallback;

    rate = strtod(value, &end);
    if (end == value || *end != '\0' || !isfinite(rate) ||
        rate < 0.01 || rate > 10000.0)
        return fallback;

    return rate;
}

double config_initial_create_rate(void)
{
    return config_rate("LM_CREATE_RATE", LM_DEFAULT_CREATE_RATE);
}

double config_initial_delete_rate(void)
{
    return config_rate("LM_DELETE_RATE", LM_DEFAULT_DELETE_RATE);
}

static unsigned int config_file_size(const char *name, unsigned int fallback)
{
    const char *value = getenv(name);
    char *end = NULL;
    unsigned long size;

    if (!value || !*value)
        return fallback;

    size = strtoul(value, &end, 10);
    if (end == value || *end != '\0' ||
        size < LM_MIN_FILE_MB || size > LM_MAX_FILE_MB)
        return fallback;

    return (unsigned int)size;
}

unsigned int config_file_min_mb(void)
{
    unsigned int minimum = config_file_size("LM_FILE_MIN_MB", LM_MIN_FILE_MB);
    unsigned int maximum = config_file_size("LM_FILE_MAX_MB", LM_MAX_FILE_MB);
    return minimum <= maximum ? minimum : LM_MIN_FILE_MB;
}

unsigned int config_file_max_mb(void)
{
    unsigned int minimum = config_file_size("LM_FILE_MIN_MB", LM_MIN_FILE_MB);
    unsigned int maximum = config_file_size("LM_FILE_MAX_MB", LM_MAX_FILE_MB);
    return maximum >= minimum ? maximum : LM_MAX_FILE_MB;
}

/* The environment may lower the cap for short, controlled tests, never raise it. */
unsigned int config_max_files(void)
{
    const char *value = getenv("LM_MAX_FILES");
    char *end = NULL;
    unsigned long count;

    if (!value || !*value)
        return LM_HARD_MAX_FILES;

    count = strtoul(value, &end, 10);
    if (end == value || *end != '\0' || count == 0 || count > LM_HARD_MAX_FILES)
        return LM_HARD_MAX_FILES;

    return (unsigned int)count;
}

/* Exponential inter-arrival time in milliseconds for a Poisson process. */
unsigned int poisson_delay_milliseconds(double lambda, unsigned int *seed)
{
    double uniform;
    double delay;

    if (lambda <= 0.0 || !seed)
        return 60000U;

    uniform = ((double)rand_r(seed) + 1.0) /
              ((double)RAND_MAX + 2.0);
    delay = -log(uniform) * 60000.0 / lambda;

    if (!isfinite(delay) || delay > 3600000.0)
        return 3600000U;
    if (delay < 50.0)
        return 50U;

    return (unsigned int)delay;
}

static pthread_mutex_t history_mutex = PTHREAD_MUTEX_INITIALIZER;

int history_initialize(const char *path)
{
    FILE *file;
    long length;

    pthread_mutex_lock(&history_mutex);
    file = fopen(path, "a+");
    if (!file) {
        pthread_mutex_unlock(&history_mutex);
        return -1;
    }

    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        pthread_mutex_unlock(&history_mutex);
        return -1;
    }

    length = ftell(file);
    if (length == 0)
        (void)fputs("timestamp,operation,filename,size_mb\n", file);

    if (fclose(file) != 0) {
        pthread_mutex_unlock(&history_mutex);
        return -1;
    }

    pthread_mutex_unlock(&history_mutex);
    return 0;
}

int history_append(const char *path, const char *operation,
                   const char *filename, unsigned int size_mb)
{
    FILE *file;
    int result = 0;

    pthread_mutex_lock(&history_mutex);
    file = fopen(path, "a");
    if (!file) {
        pthread_mutex_unlock(&history_mutex);
        return -1;
    }

    if (fprintf(file, "%lld,%s,%s,%u\n",
                (long long)time(NULL), operation, filename, size_mb) < 0)
        result = -1;
    if (fclose(file) != 0)
        result = -1;

    pthread_mutex_unlock(&history_mutex);
    return result;
}

/* Number of events recorded during the preceding 60 seconds (statistics only). */
double history_rate_per_minute(const char *path, const char *wanted_operation)
{
    FILE *file;
    char line[1024];
    char operation[32];
    char filename[512];
    long long timestamp;
    unsigned int size_mb;
    unsigned int count = 0;
    time_t now = time(NULL);

    pthread_mutex_lock(&history_mutex);
    file = fopen(path, "r");
    if (!file) {
        pthread_mutex_unlock(&history_mutex);
        return 0.0;
    }

    (void)fgets(line, sizeof line, file);
    while (fgets(line, sizeof line, file)) {
        if (sscanf(line, "%lld,%31[^,],%511[^,],%u",
                   &timestamp, operation, filename, &size_mb) == 4 &&
            strcmp(operation, wanted_operation) == 0 &&
            timestamp <= (long long)now &&
            (long long)now - timestamp <= 60)
            ++count;
    }

    fclose(file);
    pthread_mutex_unlock(&history_mutex);
    return (double)count;
}
