#include "lvm_manager.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>

static unsigned int worker_seed(unsigned int salt)
{
    struct timespec ts;
    (void)clock_gettime(CLOCK_REALTIME, &ts);
    return (unsigned int)ts.tv_nsec ^ (unsigned int)ts.tv_sec ^ (unsigned int)getpid() ^ salt;
}

static unsigned long long free_bytes(const char *path)
{
    struct statvfs st;
    if (statvfs(path, &st) != 0) return 0;
    return (unsigned long long)st.f_bavail * st.f_frsize;
}

static int choose_most_free(manager_t *m)
{
    size_t i;
    int best = -1;
    unsigned long long best_free = 0;
    for (i = 0; i < m->mount_count; ++i) {
        unsigned long long available = free_bytes(m->mount_points[i]);
        if (best < 0 || available > best_free) {
            best = (int)i;
            best_free = available;
        }
    }
    return best;
}

void *creator_thread(void *argument)
{
    manager_t *m = argument;
    unsigned int seed = worker_seed(0x13579U);
    for (;;) {
        unsigned int delay = poisson_delay_milliseconds(config_initial_create_rate(), &seed);
        unsigned int min_mb = config_file_min_mb(), max_mb = config_file_max_mb();
        unsigned int size_mb;
        char name[128], tmp[1024], final[1024];
        int target, fd, alloc_error;
        unsigned long long available, required;

        if (manager_wait_milliseconds(m, delay)) break;

        pthread_mutex_lock(&m->mutex);
        if (m->stopping || m->active_files >= config_max_files()) {
            pthread_mutex_unlock(&m->mutex); continue;
        }
        target = choose_most_free(m);
        pthread_mutex_unlock(&m->mutex);
        if (target < 0) continue;

        size_mb = min_mb + (unsigned int)(rand_r(&seed) % (max_mb - min_mb + 1U));
        available = free_bytes(m->mount_points[target]);
        required = ((unsigned long long)size_mb + config_min_free_mb()) * 1024ULL * 1024ULL;
        if (available <= required) {
            fprintf(stderr, "[CREATE][PAUSE] %s : espace libre %.0f Mio ; reserve minimale %u Mio + fichier %u Mio.\n",
                    m->mount_points[target], (double)available / (1024.0 * 1024.0),
                    config_min_free_mb(), size_mb);
            continue;
        }

        snprintf(name, sizeof name, "lvm_file_%ld_%u.dat", (long)time(NULL), rand_r(&seed));
        if (snprintf(tmp, sizeof tmp, "%s/.%s.tmp", m->mount_points[target], name) >= (int)sizeof tmp ||
            snprintf(final, sizeof final, "%s/%s", m->mount_points[target], name) >= (int)sizeof final) {
            fprintf(stderr, "[CREATE][ERROR] Chemin trop long.\n"); continue;
        }
        fd = open(tmp, O_CREAT | O_EXCL | O_WRONLY, 0644);
        if (fd < 0) { perror("[CREATE] open"); continue; }
        alloc_error = posix_fallocate(fd, 0, (off_t)size_mb * 1024 * 1024);
        if (alloc_error != 0) {
            fprintf(stderr, "[CREATE][PLEIN] %s : %s\n", m->mount_points[target], strerror(alloc_error));
            close(fd); unlink(tmp); continue;
        }
        if (close(fd) != 0) { perror("[CREATE] close"); unlink(tmp); continue; }

        pthread_mutex_lock(&m->mutex);
        if (m->stopping || m->active_files >= config_max_files() || rename(tmp, final) != 0) {
            int saved = errno;
            pthread_mutex_unlock(&m->mutex);
            unlink(tmp);
            if (saved) { errno = saved; perror("[CREATE] publication"); }
            continue;
        }
        ++m->active_files;
        {
            size_t active = m->active_files;
            pthread_mutex_unlock(&m->mutex);
            if (history_append(m->history_file, "CREATE", name, size_mb, m->mount_points[target]) != 0)
                perror("[HISTORY] CREATE");
            printf("[CREATE] %-32s | %3u Mio | %s | actifs %zu/%u\n",
                   name, size_mb, m->mount_points[target], active, config_max_files());
        }
    }
    return NULL;
}

typedef struct { char name[NAME_MAX + 1]; char mount[512]; } file_entry;

void *deleter_thread(void *argument)
{
    manager_t *m = argument;
    unsigned int seed = worker_seed(0x24680U);
    for (;;) {
        file_entry files[LM_HARD_MAX_FILES];
        size_t count = 0, i, selected, active = 0;
        int deleted = 0;
        unsigned int delay = poisson_delay_milliseconds(config_initial_delete_rate(), &seed);
        if (manager_wait_milliseconds(m, delay)) break;

        pthread_mutex_lock(&m->mutex);
        if (m->stopping || m->active_files == 0) {
            pthread_mutex_unlock(&m->mutex); continue;
        }
        for (i = 0; i < m->mount_count && count < LM_HARD_MAX_FILES; ++i) {
            DIR *d = opendir(m->mount_points[i]);
            struct dirent *e;
            if (!d) continue;
            while ((e = readdir(d)) != NULL && count < LM_HARD_MAX_FILES) {
                struct stat st;
                if (strncmp(e->d_name, "lvm_file_", 9) != 0) continue;
                if (fstatat(dirfd(d), e->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0 || !S_ISREG(st.st_mode))
                    continue;
                snprintf(files[count].name, sizeof files[count].name, "%s", e->d_name);
                snprintf(files[count].mount, sizeof files[count].mount, "%s", m->mount_points[i]);
                ++count;
            }
            closedir(d);
        }
        if (!count) { pthread_mutex_unlock(&m->mutex); continue; }
        selected = (size_t)(rand_r(&seed) % (unsigned int)count);
        {
            char path[1024];
            snprintf(path, sizeof path, "%s/%s", files[selected].mount, files[selected].name);
            if (unlink(path) == 0) {
                if (m->active_files) --m->active_files;
                active = m->active_files;
                deleted = 1;
            }
        }
        pthread_mutex_unlock(&m->mutex);
        if (deleted) {
            if (history_append(m->history_file, "DELETE", files[selected].name, 0, files[selected].mount) != 0)
                perror("[HISTORY] DELETE");
            printf("[DELETE] %-32s | %s | actifs %zu/%u\n",
                   files[selected].name, files[selected].mount, active, config_max_files());
        }
    }
    return NULL;
}
