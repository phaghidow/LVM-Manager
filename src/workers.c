#include "lvm_manager.h"

#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static unsigned int worker_seed(unsigned int salt)
{
    struct timespec now;

    (void)clock_gettime(CLOCK_REALTIME, &now);
    return (unsigned int)now.tv_nsec ^
           (unsigned int)now.tv_sec ^
           (unsigned int)getpid() ^ salt;
}

void *creator_thread(void *argument)
{
    manager_t *manager = argument;
    unsigned int seed = worker_seed(0x13579U);

    for (;;) {
        double recent_rate = history_rate_per_minute(manager->history_file, "CREATE");
        double rate = recent_rate > 0.0 ? recent_rate : config_initial_create_rate();
        unsigned int delay = poisson_delay_seconds(rate, &seed);
        unsigned int size_mb;
        char filename[128];
        char temporary_path[1024];
        char final_path[1024];
        int descriptor;
        int allocation_error;

        if (manager_wait_seconds(manager, delay) != 0)
            break;

        pthread_mutex_lock(&manager->mutex);
        if (manager->stopping || manager->active_files >= config_max_files()) {
            pthread_mutex_unlock(&manager->mutex);
            continue;
        }
        pthread_mutex_unlock(&manager->mutex);

        size_mb = LM_MIN_FILE_MB +
                  (unsigned int)(rand_r(&seed) %
                  (LM_MAX_FILE_MB - LM_MIN_FILE_MB + 1U));

        (void)snprintf(filename, sizeof filename, "lvm_file_%ld_%u.dat",
                       (long)time(NULL), rand_r(&seed));
        if (snprintf(temporary_path, sizeof temporary_path,
                     "%s/.%s.tmp", manager->mount_point, filename) >=
                (int)sizeof temporary_path ||
            snprintf(final_path, sizeof final_path, "%s/%s",
                     manager->mount_point, filename) >= (int)sizeof final_path) {
            fprintf(stderr, "Chemin de fichier trop long.\n");
            continue;
        }

        descriptor = open(temporary_path, O_CREAT | O_EXCL | O_WRONLY, 0644);
        if (descriptor < 0) {
            perror("open fichier temporaire");
            continue;
        }

        allocation_error = posix_fallocate(
            descriptor, 0, (off_t)size_mb * 1024 * 1024);
        if (allocation_error != 0) {
            fprintf(stderr, "posix_fallocate : %s\n", strerror(allocation_error));
            (void)close(descriptor);
            (void)unlink(temporary_path);
            continue;
        }

        if (close(descriptor) != 0) {
            perror("close fichier");
            (void)unlink(temporary_path);
            continue;
        }

        /*
         * Publication et compteur sont protégés ensemble : le Deleter ne peut
         * pas supprimer le fichier entre le rename() et l'incrémentation.
         */
        pthread_mutex_lock(&manager->mutex);
        if (manager->stopping ||
            manager->active_files >= config_max_files()) {
            pthread_mutex_unlock(&manager->mutex);
            (void)unlink(temporary_path);
            continue;
        }

        if (rename(temporary_path, final_path) != 0) {
            int saved_errno = errno;
            pthread_mutex_unlock(&manager->mutex);
            (void)unlink(temporary_path);
            errno = saved_errno;
            perror("rename fichier");
            continue;
        }

        ++manager->active_files;
        {
            size_t active = manager->active_files;
            pthread_mutex_unlock(&manager->mutex);

            if (history_append(manager->history_file, "CREATE",
                               filename, size_mb) != 0)
                perror("historique CREATE");

            printf("[CREATE] %s (%u Mo), actifs=%zu\n",
                   filename, size_mb, active);
            fflush(stdout);
        }
    }

    return NULL;
}

void *deleter_thread(void *argument)
{
    manager_t *manager = argument;
    unsigned int seed = worker_seed(0x24680U);

    for (;;) {
        DIR *directory;
        struct dirent *entry;
        char names[LM_HARD_MAX_FILES][NAME_MAX + 1];
        size_t count = 0;
        size_t selected;
        char path[1024];
        char deleted_name[NAME_MAX + 1];
        int deleted = 0;
        size_t active = 0;

        {
            double recent_rate = history_rate_per_minute(manager->history_file, "DELETE");
            double rate = recent_rate > 0.0 ? recent_rate : config_initial_delete_rate();
            unsigned int delay = poisson_delay_seconds(rate, &seed);

            if (manager_wait_seconds(manager, delay) != 0)
                break;
        }

        pthread_mutex_lock(&manager->mutex);
        if (manager->stopping || manager->active_files == 0) {
            pthread_mutex_unlock(&manager->mutex);
            continue;
        }

        directory = opendir(manager->mount_point);
        if (!directory) {
            pthread_mutex_unlock(&manager->mutex);
            perror("opendir");
            continue;
        }

        while ((entry = readdir(directory)) != NULL &&
               count < LM_HARD_MAX_FILES) {
            struct stat info;

            if (strncmp(entry->d_name, "lvm_file_", 9) != 0)
                continue;
            if (fstatat(dirfd(directory), entry->d_name, &info,
                        AT_SYMLINK_NOFOLLOW) != 0 || !S_ISREG(info.st_mode))
                continue;

            (void)snprintf(names[count], sizeof names[count], "%s", entry->d_name);
            ++count;
        }
        closedir(directory);

        if (count == 0) {
            pthread_mutex_unlock(&manager->mutex);
            continue;
        }

        selected = (size_t)(rand_r(&seed) % (unsigned int)count);
        (void)snprintf(path, sizeof path, "%s/%s",
                       manager->mount_point, names[selected]);
        (void)snprintf(deleted_name, sizeof deleted_name, "%s", names[selected]);

        if (unlink(path) == 0) {
            if (manager->active_files > 0)
                --manager->active_files;
            active = manager->active_files;
            deleted = 1;
        }
        pthread_mutex_unlock(&manager->mutex);

        if (deleted) {
            if (history_append(manager->history_file, "DELETE",
                               deleted_name, 0) != 0)
                perror("historique DELETE");
            printf("[DELETE] %s, actifs=%zu\n", deleted_name, active);
            fflush(stdout);
        }
    }

    return NULL;
}
