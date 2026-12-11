#include "lvm_manager.h"
#include <fcntl.h>

#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

int manager_wait_milliseconds(manager_t *manager, unsigned int milliseconds)
{
    struct timespec deadline;
    int result = 0;
    (void)clock_gettime(CLOCK_MONOTONIC, &deadline);
    deadline.tv_sec += (time_t)(milliseconds / 1000U);
    deadline.tv_nsec += (long)(milliseconds % 1000U) * 1000000L;
    if (deadline.tv_nsec >= 1000000000L) { ++deadline.tv_sec; deadline.tv_nsec -= 1000000000L; }
    pthread_mutex_lock(&manager->mutex);
    while (!manager->stopping && result != ETIMEDOUT) {
        result = pthread_cond_timedwait(&manager->condition, &manager->mutex, &deadline);
        if (result != 0 && result != ETIMEDOUT) break;
    }
    result = manager->stopping ? 1 : 0;
    pthread_mutex_unlock(&manager->mutex);
    return result;
}

void manager_request_stop(manager_t *manager)
{
    pthread_mutex_lock(&manager->mutex);
    manager->stopping = 1;
    pthread_cond_broadcast(&manager->condition);
    pthread_mutex_unlock(&manager->mutex);
}

static size_t count_files(const char *path)
{
    DIR *d = opendir(path);
    struct dirent *e;
    size_t count = 0;
    if (!d) return 0;
    while ((e = readdir(d)) != NULL) {
        struct stat st;
        if (strncmp(e->d_name, "lvm_file_", 9) == 0 &&
            fstatat(dirfd(d), e->d_name, &st, AT_SYMLINK_NOFOLLOW) == 0 &&
            S_ISREG(st.st_mode)) ++count;
    }
    closedir(d);
    return count;
}

int main(void)
{
    manager_t manager;
    pthread_t creator, deleter;
    pthread_condattr_t attr;
    sigset_t signals;
    struct stat st;
    size_t i;
    int c_started = 0, d_started = 0, error;

    memset(&manager, 0, sizeof manager);
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (config_prepare_directories() != 0 || config_load_mount_points(&manager) != 0) {
        fprintf(stderr, "[FATAL] Configuration invalide. LM_MOUNT_POINTS doit contenir exactement trois chemins séparés par ':' .\n");
        return 1;
    }
    if (snprintf(manager.history_file, sizeof manager.history_file, "%s",
                 config_history_file()) >= (int)sizeof manager.history_file) {
        fprintf(stderr, "[FATAL] Chemin d'historique trop long.\n"); return 1;
    }
    for (i = 0; i < manager.mount_count; ++i) {
        if (stat(manager.mount_points[i], &st) != 0 || !S_ISDIR(st.st_mode) ||
            access(manager.mount_points[i], W_OK) != 0) {
            fprintf(stderr, "[FATAL] Montage absent/non accessible : %s\n", manager.mount_points[i]);
            return 1;
        }
        manager.active_files += count_files(manager.mount_points[i]);
    }
    if (manager.active_files > config_max_files()) {
        fprintf(stderr, "[FATAL] %zu fichiers détectés, limite configurée %u.\n",
                manager.active_files, config_max_files()); return 1;
    }
    if (history_initialize(manager.history_file) != 0) { perror("history"); return 1; }

    error = pthread_mutex_init(&manager.mutex, NULL);
    if (error) { fprintf(stderr, "pthread_mutex_init: %s\n", strerror(error)); return 1; }
    error = pthread_condattr_init(&attr);
    if (error) { pthread_mutex_destroy(&manager.mutex); return 1; }
    error = pthread_condattr_setclock(&attr, CLOCK_MONOTONIC);
    if (!error) error = pthread_cond_init(&manager.condition, &attr);
    pthread_condattr_destroy(&attr);
    if (error) { pthread_mutex_destroy(&manager.mutex); return 1; }

    sigemptyset(&signals); sigaddset(&signals, SIGINT); sigaddset(&signals, SIGTERM);
    error = pthread_sigmask(SIG_BLOCK, &signals, NULL);
    if (error) { pthread_cond_destroy(&manager.condition); pthread_mutex_destroy(&manager.mutex); return 1; }

    puts("========== LVM MANAGER / GENERATEUR MULTI-VOLUMES ==========");
    for (i = 0; i < manager.mount_count; ++i)
        printf("[CONFIG] Volume %zu : %s\n", i + 1, manager.mount_points[i]);
    printf("[CONFIG] Fichiers actifs : %zu/%u | tailles : %u-%u Mio\n",
           manager.active_files, config_max_files(), config_file_min_mb(), config_file_max_mb());
    printf("[POISSON] Creation %.1f/min | suppression %.1f/min (moyennes)\n",
           config_initial_create_rate(), config_initial_delete_rate());
    printf("[HISTORY] %s\n", manager.history_file);

    error = pthread_create(&creator, NULL, creator_thread, &manager);
    if (!error) c_started = 1; else fprintf(stderr, "Creator: %s\n", strerror(error));
    if (c_started) {
        error = pthread_create(&deleter, NULL, deleter_thread, &manager);
        if (!error) d_started = 1; else fprintf(stderr, "Deleter: %s\n", strerror(error));
    }
    if (c_started && d_started) {
        int sig; error = sigwait(&signals, &sig);
        if (error) fprintf(stderr, "sigwait: %s\n", strerror(error));
    }
    manager_request_stop(&manager);
    if (c_started) pthread_join(creator, NULL);
    if (d_started) pthread_join(deleter, NULL);
    pthread_cond_destroy(&manager.condition);
    pthread_mutex_destroy(&manager.mutex);
    puts("[STOP] Arrêt propre; les fichiers restants sont conservés.");
    return c_started && d_started ? 0 : 1;
}
