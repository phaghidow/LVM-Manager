/*
 * lvm.c - stresse plusieurs volumes avec des fichiers aleatoires.
 * Usage   : ./lvm <max_size_MB> <dir1> [dir2 ...]
 * Compile : gcc -Wall -o lvm lvm.c
 *
 * Regles :
 *  - creation : dans le dossier qui a le PLUS de place libre
 *  - edition  : dans le dossier ou le fichier existe deja
 *  - suppression : toujours autorisee
 *  - creation/edition seulement si monitor.sh tourne
 */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <time.h>
#include <sys/statvfs.h>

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

/* Octets libres pour un utilisateur normal dans ce dossier (-1 si erreur). */
static long long free_bytes(const char *dir)
{
    struct statvfs st;

    if (statvfs(dir, &st) != 0)
        return -1;
    return (long long)st.f_bavail * (long long)st.f_frsize;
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
    long max_mb;
    char **dirs;
    int ndirs, i;

    if (argc < 3) {
        fprintf(stderr, "Usage: %s <max_size_MB> <dir1> [dir2 ...]\n", argv[0]);
        return 1;
    }
    max_mb = atol(argv[1]);
    if (max_mb < 1)
        max_mb = 50;
    dirs = argv + 2;
    ndirs = argc - 2;

    srand(time(NULL));
    setvbuf(stdout, NULL, _IOLBF, 0);   /* affiche chaque ligne tout de suite */

    while (1) {
        char name[16], path[512];
        int owner = -1;                 /* dossier qui contient deja ce nom */

        snprintf(name, sizeof(name), "f%d", rand() % SLOTS);
        for (i = 0; i < ndirs; i++) {   /* une seule passe : O(nb de dossiers) */
            snprintf(path, sizeof(path), "%s/%s", dirs[i], name);
            if (access(path, F_OK) == 0) {
                owner = i;
                break;
            }
        }

        if (owner >= 0 && rand() % 100 < DELETE_PCT) {
            /* Supprimer : toujours autorise */
            snprintf(path, sizeof(path), "%s/%s", dirs[owner], name);
            unlink(path);
            printf("delete %s\n", path);
        } else if (!monitor_alive()) {
            /* Ni creation ni edition sans monitor */
            printf("monitor is not running - waiting\n");
            sleep(MON_WAIT);
            continue;
        } else {
            long max = max_mb * 1024 * 1024;
            long size = 4096 + rand() % (max - 4096 + 1);  /* 4 KB .. max */
            int target = owner;         /* edition : meme dossier */

            if (target < 0) {           /* creation : dossier le plus libre */
                target = 0;
                for (i = 1; i < ndirs; i++)
                    if (free_bytes(dirs[i]) > free_bytes(dirs[target]))
                        target = i;
            }
            snprintf(path, sizeof(path), "%s/%s", dirs[target], name);

            if (write_data(path, owner >= 0 ? "ab" : "wb", size) == 0) {
                printf("%s %s (%ld KB)\n",
                       owner >= 0 ? "edit" : "create", path, size / 1024);
            } else {
                printf("write failed (disk full?) on %s - waiting %d s\n",
                       path, FULL_WAIT);
                sleep(FULL_WAIT);
                continue;
            }
        }
        usleep(PAUSE_US);
    }
    return 0;
}
