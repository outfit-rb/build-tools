/*
 * What an app on an iPhone gets that an app in the iOS Simulator doesn't:
 * a user to run as. An iPhone's /etc/passwd lists "mobile", the user
 * every app runs as. The Simulator's apps read the Mac's /etc/passwd,
 * which lists only the system's users, and run as the person at the Mac,
 * whom only the Mac's directory service lists. So getpwuid returns NULL
 * for the app's process, Apple's Libc then fails getgroups with EINVAL
 * (sys/getgroups.c), which Ruby's Process.groups and File.grpowned? call,
 * and Process.euid= has no user to look up by name.
 *
 * This library, which the app links, answers for the app's user as an
 * iPhone does: "mobile", with the process's uid and gid. It asks the
 * system first, and answers only where getpwuid or getpwnam returned
 * NULL, or getgroups failed. dyld applies the replacements listed in the
 * __DATA,__interpose section to every library the app loads, Ruby's and
 * Libc's included, and not to the app's program, which is why they are
 * in a library, not in app.c.
 */

#define _DARWIN_C_SOURCE

#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <string.h>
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

INTERPOSE(getpwuid_of_app, getpwuid);
INTERPOSE(getpwnam_of_app, getpwnam);
INTERPOSE(getpwuid_r_of_app, getpwuid_r);
INTERPOSE(getpwnam_r_of_app, getpwnam_r);
INTERPOSE(getgroups_of_app, getgroups);
