#include "creator.h"
#include "config.h"
#include "history.h"
#include "poisson.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

void *creator_thread(void *arg)
{
    manager_t *m = arg;
    for (;;) {
        double rate = history_rate_per_minute(m->history_file, "CREATE");
        unsigned int delay = poisson_delay_seconds(rate > 0.0 ? rate : config_initial_create_rate());
        if (manager_wait_seconds(m, delay) != 0) break;

        pthread_mutex_lock(&m->mutex);
        int unavailable = m->stopping || m->active_files >= LM_MAX_FILES;
        pthread_mutex_unlock(&m->mutex);
        if (unavailable) continue;

        unsigned int size_mb = LM_MIN_FILE_MB +
            (unsigned int)(rand() % (LM_MAX_FILE_MB - LM_MIN_FILE_MB + 1));
        char filename[128], temp_path[640], final_path[640];
        (void)snprintf(filename, sizeof filename, "lvm_file_%ld_%u.dat",
                       (long)time(NULL), (unsigned int)rand());
        (void)snprintf(temp_path, sizeof temp_path, "%s/.%s.tmp", m->mount_point, filename);
        (void)snprintf(final_path, sizeof final_path, "%s/%s", m->mount_point, filename);

        int fd = open(temp_path, O_CREAT | O_EXCL | O_WRONLY, 0644);
        if (fd < 0) { perror("open fichier temporaire"); continue; }
        int error_code = posix_fallocate(fd, 0, (off_t)size_mb * 1024 * 1024);
        if (error_code != 0) {
            fprintf(stderr, "posix_fallocate a échoué (code %d)\n", error_code);
            (void)close(fd);
            (void)unlink(temp_path);
            continue;
        }
        if (close(fd) != 0) {
            perror("close fichier");
            (void)unlink(temp_path);
            continue;
        }
        /* Publication atomique : le thread Deleter ne voit que les fichiers complets. */
        if (rename(temp_path, final_path) != 0) {
            perror("rename fichier");
            (void)unlink(temp_path);
            continue;
        }

        pthread_mutex_lock(&m->mutex);
        m->active_files++;
        size_t active = m->active_files;
        pthread_cond_broadcast(&m->condition);
        pthread_mutex_unlock(&m->mutex);

        if (history_append(m->history_file, "CREATE", filename, size_mb) != 0)
            perror("historique CREATE");
        printf("[CREATE] %s (%u Mo), actifs=%zu\n", filename, size_mb, active);
        fflush(stdout);
    }
    return NULL;
}
