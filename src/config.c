#include "config.h"
#include <errno.h>
#include <stdlib.h>
#include <sys/stat.h>

int config_prepare_directories(void)
{
    if (mkdir("logs", 0755) != 0 && errno != EEXIST) return -1;
    return 0;
}
const char *config_mount_point(void)
{
    const char *v = getenv("LM_MOUNT_POINT");
    return v && *v ? v : LM_DEFAULT_MOUNT_POINT;
}
const char *config_history_file(void)
{
    const char *v = getenv("LM_HISTORY_FILE");
    return v && *v ? v : LM_DEFAULT_HISTORY_FILE;
}
static double rate(const char *key, double fallback)
{
    const char *v = getenv(key);
    char *end = NULL;
    double n;
    if (!v || !*v) return fallback;
    n = strtod(v, &end);
    return end != v && *end == '\0' && n > 0.0 ? n : fallback;
}
double config_initial_create_rate(void) { return rate("LM_CREATE_RATE", LM_DEFAULT_CREATE_RATE); }
double config_initial_delete_rate(void) { return rate("LM_DELETE_RATE", LM_DEFAULT_DELETE_RATE); }
