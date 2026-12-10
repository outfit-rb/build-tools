/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * OpenSSL's default CA certificates in an Android app, compiled into
 * Ruby's openssl extension, openssl.so, where OpenSSL is linked in.
 *
 * OpenSSL reads no environment variable in an Android app: it reads
 * them only through ossl_safe_getenv, which refuses them in a process
 * whose AT_SECURE is set (crypto/uid.c, OPENSSL_issetugid, at 3.5.10),
 * and every app inherits AT_SECURE from zygote, which Android starts in
 * an SELinux domain of its own. So PORTABLE_RUBY_SSL_CERT_FILE, which
 * openssl.rb sets before it loads openssl.so, and which OpenSSL reads on
 * iOS, as on a desktop (tasks/runtime_builder/certificates.rb), would go
 * unread by OpenSSL, which would trust only its compiled-in file, the
 * build machine's. The extension is linked with the linker's own
 * --wrap=X509_get_default_cert_file (RubySource.openssl_extconf, in
 * tasks/runtime_builder/ruby_source.rb), which sends OpenSSL's every call
 * of that function here, so its default file is the one that variable
 * names, read with getenv, which AT_SECURE does not stop: SSL_CERT_FILE's,
 * or else the ruby's own libexec/cert.pem, as on a desktop; and
 * OpenSSL::X509::DEFAULT_CERT_FILE names it.
 */

#include <stdlib.h>

/* OpenSSL's own X509_get_default_cert_file, and the one linked in its place. */
const char *__real_X509_get_default_cert_file(void);
const char *__wrap_X509_get_default_cert_file(void);

const char *
__wrap_X509_get_default_cert_file(void)
{
    const char *named = getenv("PORTABLE_RUBY_SSL_CERT_FILE");

    return named != NULL && named[0] != '\0' ? named : __real_X509_get_default_cert_file();
}
