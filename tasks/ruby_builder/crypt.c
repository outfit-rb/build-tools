/* The crypt_r that a glibc Linux ruby's String#crypt calls, over musl's
 * hash functions (RubyBuilder::Crypt compiles both).
 *
 * It stands in for musl's crypt_r.c, which returns "*" where it can't
 * hash, and Ruby would give a program that string as the hash. For a
 * setting of a format it lacks, such as yescrypt's, musl's returns a
 * traditional DES hash, which any password with the same first eight
 * characters matches. This one fails with an errno, which Ruby raises, as
 * the crypt_r of most Linux distributions, libxcrypt's, does. */

#include <crypt.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

/* The longest key each function hashes: RubyBuilder::Crypt gives musl's
 * SHA-2 functions the same limit. */
#define KEY_LIMIT 511

typedef char *hash_function(const char *key, const char *setting, char *output);

hash_function __crypt_des, __crypt_md5, __crypt_blowfish, __crypt_sha256, __crypt_sha512;

static const char base64[] = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";

/* Whether every character of the setting may be in /etc/shadow's field. */
static int storable(const char *setting)
{
    for (; *setting; setting++) {
        if (*setting <= ' ' || *setting > '~' || strchr("!*:;\\", *setting)) return 0;
    }
    return 1;
}

/* Whether the setting of a SHA-2 hash, after its prefix, gives no number of
 * rounds, or one its function computes. musl raises a number below 1000 to
 * 1000, and the hash would then be another setting's. */
static int computable_rounds(const char *setting)
{
    static const char name[] = "rounds=";
    char *end;
    unsigned long rounds;

    if (strncmp(setting, name, sizeof name - 1) != 0) return 1;
    setting += sizeof name - 1;
    if (*setting < '1' || *setting > '9') return 0;
    rounds = strtoul(setting, &end, 10);
    return *end == '$' && rounds >= 1000 && rounds <= 999999999;
}

/* bigcrypt, some Unixes' DES hash of up to 128 characters of the key: a
 * traditional hash of each 8 of them, each salted with the first two
 * characters of the one before it. musl lacks it. */
static char *big_des(const char *key, const char *setting, char *output)
{
    char part[14];
    char *end = output + 2;
    int count;

    memcpy(output, setting, 2);
    for (count = 0; count < 16; count++) {
        if (__crypt_des(key, setting, part) != part) return NULL;
        memcpy(end, part + 2, sizeof part - 2);
        setting = end;
        end += sizeof part - 3;
        key += strnlen(key, 8);
        if (!*key) break;
    }
    return output;
}

/* BSDi's extended DES. libxcrypt takes no rounds ("....") as one ("/..."),
 * and musl's function refuses it. */
static char *extended_des(const char *key, const char *setting, char *output)
{
    char once[10] = "_/...";
    char *hash;

    if (strncmp(setting, "_....", 5) != 0) return __crypt_des(key, setting, output);
    strncpy(once + 5, setting + 5, 4);
    hash = __crypt_des(key, once, output);
    if (hash == output) output[1] = '.';
    return hash;
}

/* The function for a setting with no prefix: only a hash of bigcrypt's is
 * longer than a traditional one. */
static hash_function *des_for(const char *setting)
{
    if (strspn(setting, base64) < 2) return NULL;
    return strlen(setting) > 13 ? big_des : __crypt_des;
}

/* The function that computes the format of the setting, or NULL. */
static hash_function *function_for(const char *setting)
{
    if (setting[0] == '_') return extended_des;
    if (setting[0] != '$') return des_for(setting);
    if (strncmp(setting, "$1$", 3) == 0) return __crypt_md5;
    if (strncmp(setting, "$2", 2) == 0 && setting[2] && setting[3] == '$') return __crypt_blowfish;
    if (strncmp(setting, "$5$", 3) == 0 && computable_rounds(setting + 3)) return __crypt_sha256;
    if (strncmp(setting, "$6$", 3) == 0 && computable_rounds(setting + 3)) return __crypt_sha512;
    return NULL;
}

__attribute__((visibility("hidden")))
char *crypt_r(const char *key, const char *setting, struct crypt_data *data)
{
    hash_function *function = storable(setting) ? function_for(setting) : NULL;
    char *hash;

    if (strnlen(key, KEY_LIMIT + 1) > KEY_LIMIT) {
        errno = ERANGE;
        return NULL;
    }
    hash = function ? function(key, setting, (char *)data) : NULL;
    /* musl's functions return the one character "*" or "x" when they fail. */
    if (!hash || !hash[0] || !hash[1]) {
        errno = EINVAL;
        return NULL;
    }
    return hash;
}
