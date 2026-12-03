/*
 * lvm.c - remplit un dossier avec des fichiers aleatoires pour stresser un LV.
 * Usage : ./lvm <dir> [max_size_MB]     (defaut : 50)
 * Compile : gcc -Wall -o lvm lvm.c
 */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <time.h>

/* Valeurs modifiables */
#define PIDFILE    "/tmp/lv_monitor.pid"  /* ecrit par monitor.sh        */
#define SLOTS      100                    /* noms de fichiers f0..f99    */
#define DELETE_PCT 50                     /* % de chance de supprimer    */
#define PAUSE_US   200000                 /* pause entre actions : 200ms */
#define FULL_WAIT  3                      /* attente si disque plein (s) */
#define MON_WAIT   2                      /* attente si pas de monitor   */

/* Renvoie 1 si monitor.sh tourne, 0 sinon. */
static int monitor_alive(void)
{
    FILE *f = fopen(PIDFILE, "r");
    int pid = 0;

    if (f == NULL)
        return 0;
    if (fscanf(f, "%d", &pid) != 1)
        pid = 0;
    fclose(f);
    if (pid <= 0)
        return 0;
    if (kill(pid, 0) == 0)
        return 1;
    return errno == EPERM;      /* EPERM = le process existe (il est root) */
}

/* Ecrit 'size' octets dans 'path' (mode "wb" = creer, "ab" = ajouter).
 * Renvoie 0 si OK, -1 si l'ecriture echoue (disque plein...). */
static int write_data(const char *path, const char *mode, long size)
{
    static char buf[65536];
    FILE *f = fopen(path, mode);
    long done = 0;

    if (f == NULL)
        return -1;
    while (done < size) {
        long n = size - done;
        if (n > (long)sizeof(buf))
            n = sizeof(buf);
        if (fwrite(buf, 1, n, f) != (size_t)n) {
            fclose(f);
            return -1;
        }
        done += n;
    }
    return fclose(f) == 0 ? 0 : -1;  /* fclose vide le tampon : peut echouer */
}

int main(int argc, char *argv[])
{
    long max_mb = 50;

    if (argc < 2) {
        fprintf(stderr, "Usage: %s <dir> [max_size_MB]\n", argv[0]);
        return 1;
    }
    if (argc >= 3)
        max_mb = atol(argv[2]);
    if (max_mb < 1)
        max_mb = 50;

    srand(time(NULL));
    setvbuf(stdout, NULL, _IOLBF, 0);   /* affiche chaque ligne tout de suite */

    while (1) {
        char path[512];
        int exists;

        snprintf(path, sizeof(path), "%s/f%d", argv[1], rand() % SLOTS);
        exists = (access(path, F_OK) == 0);

        if (exists && rand() % 100 < DELETE_PCT) {
            /* Supprimer : toujours autorise */
            unlink(path);
            printf("delete %s\n", path);
        } else if (!monitor_alive()) {
            /* Ni creation ni edition sans monitor */
            printf("monitor is not running - waiting\n");
            sleep(MON_WAIT);
            continue;
        } else {
            /* Taille aleatoire entre 4 KB et max_mb MB */
            long max = max_mb * 1024 * 1024;
            long size = 4096 + rand() % (max - 4096 + 1);
            const char *action = exists ? "edit" : "create";

            if (write_data(path, exists ? "ab" : "wb", size) == 0) {
                printf("%s %s (%ld KB)\n", action, path, size / 1024);
            } else {
                printf("write failed (disk full?) on %s - waiting %d s\n",
                       path, FULL_WAIT);
                sleep(FULL_WAIT);
                continue;
            }
        }
        fflush(stdout);
        usleep(PAUSE_US);
    }
    return 0;
}
