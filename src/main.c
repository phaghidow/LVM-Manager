#include "lvm_manager.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

int manager_wait_seconds(manager_t *manager, unsigned int seconds)
{
    struct timespec deadline;
    int result = 0;

    (void)clock_gettime(CLOCK_MONOTONIC, &deadline);
    deadline.tv_sec += (time_t)seconds;

    pthread_mutex_lock(&manager->mutex);
    while (!manager->stopping && result != ETIMEDOUT) {
        result = pthread_cond_timedwait(
            &manager->condition, &manager->mutex, &deadline);
        if (result != 0 && result != ETIMEDOUT)
            break;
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

static size_t count_managed_files(const char *path)
{
    DIR *directory = opendir(path);
    struct dirent *entry;
    size_t count = 0;

    if (!directory)
        return 0;

    while ((entry = readdir(directory)) != NULL) {
        struct stat info;

        if (strncmp(entry->d_name, "lvm_file_", 9) == 0 &&
            fstatat(dirfd(directory), entry->d_name, &info,
                    AT_SYMLINK_NOFOLLOW) == 0 &&
            S_ISREG(info.st_mode))
            ++count;
    }

    closedir(directory);
    return count;
}

int main(void)
{
    manager_t manager;
    pthread_t creator;
    pthread_t deleter;
    pthread_condattr_t condition_attributes;
    sigset_t signals;
    struct stat mount_info;
    size_t detected;
    int creator_started = 0;
    int deleter_started = 0;
    int error;

    memset(&manager, 0, sizeof manager);

    if (config_prepare_directories() != 0) {
        perror("Préparation du dossier logs");
        return 1;
    }

    if (snprintf(manager.mount_point, sizeof manager.mount_point, "%s",
                 config_mount_point()) >= (int)sizeof manager.mount_point ||
        snprintf(manager.history_file, sizeof manager.history_file, "%s",
                 config_history_file()) >= (int)sizeof manager.history_file) {
        fprintf(stderr, "Chemin de configuration trop long.\n");
        return 1;
    }

    if (stat(manager.mount_point, &mount_info) != 0 ||
        !S_ISDIR(mount_info.st_mode) || access(manager.mount_point, W_OK) != 0) {
        fprintf(stderr, "Répertoire absent ou non accessible en écriture : %s\n",
                manager.mount_point);
        return 1;
    }

    if (history_initialize(manager.history_file) != 0) {
        perror("Initialisation de l'historique");
        return 1;
    }

    error = pthread_mutex_init(&manager.mutex, NULL);
    if (error != 0) {
        fprintf(stderr, "pthread_mutex_init : %s\n", strerror(error));
        return 1;
    }

    error = pthread_condattr_init(&condition_attributes);
    if (error != 0) {
        fprintf(stderr, "pthread_condattr_init : %s\n", strerror(error));
        pthread_mutex_destroy(&manager.mutex);
        return 1;
    }

    error = pthread_condattr_setclock(&condition_attributes, CLOCK_MONOTONIC);
    if (error == 0)
        error = pthread_cond_init(&manager.condition, &condition_attributes);
    pthread_condattr_destroy(&condition_attributes);

    if (error != 0) {
        fprintf(stderr, "Initialisation condition variable : %s\n", strerror(error));
        pthread_mutex_destroy(&manager.mutex);
        return 1;
    }

    detected = count_managed_files(manager.mount_point);
    manager.active_files = detected;

    sigemptyset(&signals);
    sigaddset(&signals, SIGINT);
    sigaddset(&signals, SIGTERM);
    error = pthread_sigmask(SIG_BLOCK, &signals, NULL);
    if (error != 0) {
        fprintf(stderr, "pthread_sigmask : %s\n", strerror(error));
        pthread_cond_destroy(&manager.condition);
        pthread_mutex_destroy(&manager.mutex);
        return 1;
    }

    printf("LVM Manager actif sur %s (%zu fichiers détectés, plafond %u).\n",
           manager.mount_point, manager.active_files, config_max_files());
    puts("Arrêt propre avec Ctrl+C.");

    error = pthread_create(&creator, NULL, creator_thread, &manager);
    if (error == 0)
        creator_started = 1;
    else
        fprintf(stderr, "Création du thread Creator : %s\n", strerror(error));

    if (creator_started) {
        error = pthread_create(&deleter, NULL, deleter_thread, &manager);
        if (error == 0)
            deleter_started = 1;
        else
            fprintf(stderr, "Création du thread Deleter : %s\n", strerror(error));
    }

    if (creator_started && deleter_started) {
        int received_signal;
        error = sigwait(&signals, &received_signal);
        if (error != 0)
            fprintf(stderr, "sigwait : %s\n", strerror(error));
    }

    manager_request_stop(&manager);

    if (creator_started)
        pthread_join(creator, NULL);
    if (deleter_started)
        pthread_join(deleter, NULL);

    pthread_cond_destroy(&manager.condition);
    pthread_mutex_destroy(&manager.mutex);
    puts("Arrêt terminé; les fichiers restants sont conservés.");

    return creator_started && deleter_started ? 0 : 1;
}
