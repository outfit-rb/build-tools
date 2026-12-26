/*
 * What an app on an iPhone gets that an app in the iOS Simulator doesn't:
 * a user to run as, and a refusal of each program it tries to start.
 *
 * An iPhone's /etc/passwd lists "mobile", the user every app runs as. The
 * Simulator's apps read the Mac's /etc/passwd, which lists only the
 * system's users, and run as the person at the Mac, whom only the Mac's
 * directory service lists. So getpwuid returns NULL for the app's
 * process, Apple's Libc then fails getgroups with EINVAL
 * (sys/getgroups.c), which Ruby's Process.groups and File.grpowned? call,
 * and Process.euid= has no user to look up by name. This library answers
 * for the app's user as an iPhone does: "mobile", with the process's uid
 * and gid. It asks the system first, and answers only where getpwuid or
 * getpwnam returned NULL, or getgroups failed.
 *
 * posix_spawn returns EPERM to an app on an iPhone, whatever it is to
 * start (outfit-rb/build-tools#82), where the Simulator lets an app start
 * the Mac's programs. Libc's popen starts its shell with posix_spawn, and
 * the iOS ruby starts a command of backticks and IO.popen with popen, so
 * this library's posix_spawn makes them do what they do on an iPhone:
 * popen returns a stream with nothing in it, and pclose exit status 127
 * (Libc's gen/FreeBSD/popen.c).
 *
 * execve and the calls that end in it return EPERM to such an app too,
 * where the Simulator would replace the app with the Mac's program, which
 * ends the launch. Ruby's exec makes them, so this library refuses them
 * whatever SPEC_PROGRAMS says, since a program that takes the app's place
 * sets nothing up. A folder, and a file that nobody may execute, get
 * EACCES instead: XNU's exec_check_permissions gives it before it asks the
 * app's sandbox (bsd/kern/kern_exec.c, lines 7400 to 7467, at
 * xnu-12377.121.6). XNU makes that check on every Apple system, so it
 * isn't a program refused. posix_spawn has no such exception, since XNU
 * refuses the new process before it looks at the file.
 *
 * Ruby's spawn and system call none of these: the iOS ruby, built without
 * fork, fails them itself (outfit-rb/patches'
 * process-spawn-without-system), and ios.mspec sees that in $?.
 *
 * A spec file may still start a program of the Mac's while it sets up,
 * before its examples or between them, when ios.mspec sets SPEC_PROGRAMS
 * to "start": some ask id for the process's group as they load, and run
 * no example without an answer, those that start no program included.
 * Whenever this refuses a program, it sets SPEC_PROGRAMS to "refused",
 * which ios.mspec reads.
 *
 * dyld applies the replacements listed in the __DATA,__interpose section
 * to every library the app loads, Ruby's and Libc's included, and not to
 * the app's program, which is why they are in a library that the app
 * links, not in app.c.
 */

#define _DARWIN_C_SOURCE

#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define INTERPOSE(replacement, replacee) \
    __attribute__((used)) static struct { const void *with; const void *of; } interpose_##replacee \
        __attribute__((section("__DATA,__interpose"))) = { (const void *)(unsigned long)&replacement, (const void *)(unsigned long)&replacee }

/* getgroups as the kernel answers it, which has no need of a user. */
extern int kernel_getgroups(int, gid_t[]) __asm("_getgroups");

static const char NAME[] = "mobile";

/* The text of mobile's entry in an iPhone's /etc/passwd, each string ended by its NUL. */
static const char STRINGS[] = "mobile\0*\0\0Mobile User\0/var/mobile\0/bin/sh";

/* How many bytes an entry's strings take in a buffer, the NUL that ends the last included. */
enum { STRINGS_SIZE = sizeof STRINGS };

/*
 * Fills +entry+ as an iPhone's /etc/passwd gives mobile's, with the
 * strings in +buffer+, which holds +size+ bytes, and returns 0, or
 * ERANGE when they don't fit.
 */
static int
fill(struct passwd *entry, char *buffer, size_t size)
{
    char *at = buffer;

    if (size < STRINGS_SIZE) return ERANGE;
    memcpy(buffer, STRINGS, STRINGS_SIZE);
    memset(entry, 0, sizeof *entry);
    entry->pw_name = at;
    entry->pw_passwd = at += sizeof "mobile";
    entry->pw_class = at += sizeof "*";
    entry->pw_gecos = at += sizeof "";
    entry->pw_dir = at += sizeof "Mobile User";
    entry->pw_shell = at += sizeof "/var/mobile";
    entry->pw_uid = getuid();
    entry->pw_gid = getgid();
    return 0;
}

static struct passwd mobile;
static char mobile_strings[STRINGS_SIZE];

/* mobile's entry, in storage that stays, as getpwuid and getpwnam return. */
static struct passwd *
mobile_entry(void)
{
    fill(&mobile, mobile_strings, sizeof mobile_strings);
    return &mobile;
}

static struct passwd *
getpwuid_of_app(uid_t uid)
{
    struct passwd *found = getpwuid(uid);

    return (found || uid != getuid()) ? found : mobile_entry();
}

static struct passwd *
getpwnam_of_app(const char *name)
{
    struct passwd *found = getpwnam(name);

    return (found || strcmp(name, NAME) != 0) ? found : mobile_entry();
}

static int
getpwuid_r_of_app(uid_t uid, struct passwd *entry, char *buffer, size_t size, struct passwd **result)
{
    int error = getpwuid_r(uid, entry, buffer, size, result);

    if (error != 0 || *result || uid != getuid()) return error;
    error = fill(entry, buffer, size);
    *result = error ? NULL : entry;
    return error;
}

static int
getpwnam_r_of_app(const char *name, struct passwd *entry, char *buffer, size_t size, struct passwd **result)
{
    int error = getpwnam_r(name, entry, buffer, size, result);

    if (error != 0 || *result || strcmp(name, NAME) != 0) return error;
    error = fill(entry, buffer, size);
    *result = error ? NULL : entry;
    return error;
}

static int
getgroups_of_app(int size, gid_t groups[])
{
    int found = getgroups(size, groups);

    return found >= 0 ? found : kernel_getgroups(size, groups);
}

/* The Mac's programs, found by name, with none of the variables the Simulator gives an app. */
static char *const setup_environment[] = {(char *)"PATH=/usr/bin:/bin", NULL};

/* Says that a program was refused, and returns the error each call that starts one gives. */
static int
refuse(void)
{
    setenv("SPEC_PROGRAMS", "refused", 1);
    return EPERM;
}

static int
posix_spawn_of_app(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions, const posix_spawnattr_t *attributes,
    char *const argv[], char *const envp[])
{
    const char *programs = getenv("SPEC_PROGRAMS");

    (void)envp;
    if (!programs || strcmp(programs, "start") != 0) return refuse();
    return posix_spawn(pid, path, actions, attributes, argv, setup_environment);
}

/* Whether XNU takes the file at +path+ for no program at all: anything but a regular file, or one with no execute bit. */
static int
no_program(const char *path)
{
    struct stat file;

    if (stat(path, &file) != 0) return 0;
    return !S_ISREG(file.st_mode) || !(file.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH));
}

static int
refuse_exec(const char *path)
{
    errno = no_program(path) ? EACCES : refuse();
    return -1;
}

static int
execve_of_app(const char *path, char *const argv[], char *const envp[])
{
    (void)argv;
    (void)envp;
    return refuse_exec(path);
}

static int
execv_of_app(const char *path, char *const argv[])
{
    (void)argv;
    return refuse_exec(path);
}

static int
execl_of_app(const char *path, const char *first, ...)
{
    (void)first;
    return refuse_exec(path);
}

static int
execle_of_app(const char *path, const char *first, ...)
{
    (void)first;
    return refuse_exec(path);
}

INTERPOSE(execve_of_app, execve);
INTERPOSE(execv_of_app, execv);
INTERPOSE(execl_of_app, execl);
INTERPOSE(execle_of_app, execle);
INTERPOSE(getpwuid_of_app, getpwuid);
INTERPOSE(getpwnam_of_app, getpwnam);
INTERPOSE(getpwuid_r_of_app, getpwuid_r);
INTERPOSE(getpwnam_r_of_app, getpwnam_r);
INTERPOSE(getgroups_of_app, getgroups);
INTERPOSE(posix_spawn_of_app, posix_spawn);
