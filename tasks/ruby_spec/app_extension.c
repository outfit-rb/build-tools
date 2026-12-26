/*
 * A gem's C extension, as an app holds one: the iOS check compiles it
 * against the ruby's headers and puts it in the app as an app's build puts
 * a gem's there, in a framework with a link where Ruby loads it from
 * (RubySpec::Phone::Simulator). A script in the app then calls it
 * (RubySpec::Phone::EXTENSION_SCRIPT), to show that what an extension asks
 * of Ruby's threads works on the app's system: rb_nogvl,
 * rb_thread_lock_native_thread, and a call from a Ractor.
 */

#include <ruby.h>
#include <ruby/thread.h>

#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <unistd.h>

/* Ruby's pipes don't block a read, so this waits for the byte before it reads it. */
static void *
read_byte(void *descriptor)
{
    struct pollfd ready = {.fd = *(int *)descriptor, .events = POLLIN};
    char byte;

    if (poll(&ready, 1, -1) != 1) return (void *)(intptr_t)-1;
    return (void *)(intptr_t)read(ready.fd, &byte, 1);
}

/* Reads a byte from the file descriptor without Ruby's lock on its VM, and returns how many it read. */
static VALUE
wait_for_byte(VALUE self, VALUE descriptor)
{
    int number = NUM2INT(descriptor);

    (void)self;
    return LONG2NUM((long)(intptr_t)rb_nogvl(read_byte, &number, RUBY_UBF_IO, NULL, 0));
}

/* Keeps the calling thread on one native thread, and returns whether it had none to itself before. */
static VALUE
lock_native_thread(VALUE self)
{
    (void)self;
    return rb_thread_lock_native_thread() ? Qtrue : Qfalse;
}

/* A number for the native thread that runs the caller. */
static VALUE
native_thread(VALUE self)
{
    (void)self;
    return ULL2NUM((unsigned long long)(uintptr_t)pthread_self());
}

RUBY_FUNC_EXPORTED void
Init_app_extension(void)
{
    VALUE extension = rb_define_module("AppExtension");

    rb_ext_ractor_safe(true);
    rb_define_singleton_method(extension, "wait_for_byte", wait_for_byte, 1);
    rb_define_singleton_method(extension, "lock_native_thread", lock_native_thread, 0);
    rb_define_singleton_method(extension, "native_thread", native_thread, 0);
}
