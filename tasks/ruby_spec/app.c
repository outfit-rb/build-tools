/*
 * The app that runs ruby/spec on a phone's ruby (RubySpec::Phone): a
 * program that embeds the ruby, as Embedder's does on a desktop, in an
 * app for the iOS Simulator or for Android's emulator.
 *
 * On iOS the app first makes the file "started" in that folder, by which
 * the check tells a launch that the Simulator never started from one in
 * which the app started and failed.
 *
 * Each launch runs Ruby once. The app reads what to run from its own
 * folder of files, where the check wrote it: "environment", a
 * NAME=VALUE line for each variable to set, and "arguments", a line for
 * each of Ruby's arguments after the program's name. Ruby's standard
 * output and standard error go to "output.txt" there, and once Ruby has
 * finished, its exit status goes to "status", which is how the check
 * knows the launch is over. The folder is the app's home on iOS and its
 * files folder on Android, which the check reaches from outside the app.
 *
 * Ruby runs on a thread of its own with a stack of STACK bytes, the
 * 8 MB a Linux desktop's main thread has, where a new thread gets less
 * by default, since an Android activity's main thread must go on
 * answering the system. Ruby takes its prefix from ruby_embed_libruby_path
 * (outfit-rb/patches' ruby-embed-libruby-path.patch), since the file
 * dladdr would name holds no lib/ruby beside it: on iOS the app's
 * Frameworks folder, and on Android the app's folder of native
 * libraries. The process ends with _exit once the status is written,
 * since on Android the runtime's handlers that exit would run belong to
 * a process the app does not own the end of.
 */

#include <ruby.h>

#include <fcntl.h>
#include <limits.h>
#include <locale.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __ANDROID__
#include <android/native_activity.h>
#else
#include <mach-o/dyld.h>
#endif

RUBY_EXTERN const char *ruby_embed_libruby_path;

enum { STACK = 8 << 20, SOFTWARE = 70, NO_INPUT = 66 };

static char folder[PATH_MAX];
static char libruby[PATH_MAX];
static int status = SOFTWARE;

/* The whole of the file name in the folder, or NULL when there is none. */
static char *
read_file(const char *name)
{
    char path[PATH_MAX];
    FILE *file;
    char *text;
    long size;

    snprintf(path, sizeof path, "%s/%s", folder, name);
    if (!(file = fopen(path, "rb"))) return NULL;
    fseek(file, 0, SEEK_END);
    size = ftell(file);
    fseek(file, 0, SEEK_SET);
    text = calloc((size_t)size + 1, 1);
    if (text && fread(text, 1, (size_t)size, file) != (size_t)size) text[0] = '\0';
    fclose(file);
    return text;
}

/* The lines of text, which keeps them, after first, a NULL after the last. */
static char **
split_lines(char *text, const char *first, int *count)
{
    char **lines = calloc(strlen(text) + 3, sizeof *lines);
    char *rest = text;
    char *line;

    *count = 0;
    if (first) lines[(*count)++] = (char *)first;
    while ((line = strtok_r(rest, "\n", &rest))) lines[(*count)++] = line;
    return lines;
}

/* Writes text as the file name in the folder. */
static void
write_file(const char *name, const char *text)
{
    char path[PATH_MAX];
    FILE *file;

    snprintf(path, sizeof path, "%s/%s", folder, name);
    if ((file = fopen(path, "w"))) {
        fputs(text, file);
        fclose(file);
    }
}

static void
write_status(int value)
{
    char line[16];

    snprintf(line, sizeof line, "%d\n", value);
    write_file("status", line);
}

static void *
run(void *unused)
{
    char output[PATH_MAX];
    char *environment = read_file("environment");
    char *arguments = read_file("arguments");
    char **argv;
    int argc;
    int fd;

    (void)unused;
    if (!environment || !arguments) {
        status = NO_INPUT;
        return NULL;
    }
    argv = split_lines(environment, NULL, &argc);
    for (int index = 0; index < argc; index++) putenv(argv[index]);
    snprintf(output, sizeof output, "%s/output.txt", folder);
    fd = open(output, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    close(fd);
    argv = split_lines(arguments, "ruby", &argc);
    ruby_embed_libruby_path = libruby;
    ruby_sysinit(&argc, &argv);
    {
        RUBY_INIT_STACK;
        ruby_init();
        status = ruby_run_node(ruby_options(argc, argv));
    }
    return NULL;
}

static void
start(void)
{
    pthread_attr_t attributes;
    pthread_t thread;

    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, STACK);
    pthread_create(&thread, &attributes, run, NULL);
    pthread_join(thread, NULL);
    fflush(NULL);
    write_status(status);
    _exit(status);
}

#ifdef __ANDROID__
enum { ENDED_IN_EXIT = 134 };

static pid_t app;

/*
 * Ends a child the app's process forked that calls exit, as Android's
 * framework can on a phone: there exit runs the destructors of the
 * framework's C++ statics, and libbinder aborts a forked child when one
 * of them releases a binder proxy, as libgraphicsenv's proxy of the GPU
 * service does. Whether exit ends a forked child differs from one
 * device to another: ruby/spec's examples of fork { exit 42 } passed in
 * the emulator's app, while the child of fork { exit 3 } aborted in an
 * app built the same way on a phone. With this handler the check fails
 * a ruby whose forked child calls exit, on the emulator as on a phone.
 */
static void
end_forked_child(void)
{
    static const char message[] = "app.c: exit ran in a forked child\n";

    if (getpid() == app) return;
    write(STDERR_FILENO, message, sizeof message - 1);
    _exit(ENDED_IN_EXIT);
}

static void *
start_on_android(void *unused)
{
    (void)unused;
    start();
    return NULL;
}

/* The folder of files, and the app's Ruby in "ruby" there, where the check puts both. */
void
ANativeActivity_onCreate(ANativeActivity *activity, void *saved, size_t size)
{
    pthread_t thread;

    (void)saved;
    (void)size;
    snprintf(folder, sizeof folder, "%s", activity->internalDataPath);
    snprintf(libruby, sizeof libruby, "%s/ruby/lib/libruby.so", activity->internalDataPath);
    /* Android starts an app's process with no HOME, where the desktops'
     * checks run with one, and ruby/spec's examples of File.expand_path
     * read ENV["HOME"] as they start. A program that embeds Ruby on
     * Android sets it, to the folder it gives Ruby; a variable the
     * check's "environment" gives replaces it. */
    setenv("HOME", folder, 0);
    app = getpid();
    atexit(end_forked_child);
    pthread_create(&thread, NULL, start_on_android, NULL);
    pthread_detach(thread);
}
#else
/* The app's home, and the app's Ruby in its bundle, beside its program. */
int
main(void)
{
    char program[PATH_MAX];
    uint32_t size = sizeof program;

    if (_NSGetExecutablePath(program, &size) != 0) return SOFTWARE;
    *strrchr(program, '/') = '\0';
    snprintf(libruby, sizeof libruby, "%s/lib/libruby.dylib", program);
    snprintf(folder, sizeof folder, "%s", getenv("HOME"));
    write_file("started", "");
    /* Ruby's own main() makes the process's character set that of the
     * environment's locale with setlocale, which ruby_sysinit leaves to
     * the program that embeds Ruby. iOS starts an app with no LANG, so
     * the app sets one, as the desktops' checks run in a UTF-8 locale;
     * a variable the check's "environment" gives replaces it. */
    setenv("LANG", "en_US.UTF-8", 0);
    setlocale(LC_CTYPE, "");
    start();
    return SOFTWARE;
}
#endif
