#ifndef LM_HISTORY_H
#define LM_HISTORY_H
int history_initialize(const char *path);
int history_append(const char *path, const char *operation, const char *filename, unsigned int size_mb);
double history_rate_per_minute(const char *path, const char *operation);
#endif
