# frozen_string_literal: true

require "fileutils"
require "openssl"
require "socket"

module RubySpec
  module Phone
    # Android's emulator, as a device Phone runs ruby/spec on: an APK made
    # of the Android ruby's AAR, installed on an emulator of one of the
    # images inputs/phones.yml pins, which the check boots with KVM and
    # stops.
    #
    # The APK holds no code but its native libraries: app.c as a
    # NativeActivity's library, which the system loads in an app's process,
    # with the app's user, SELinux domain, and seccomp filter, beside the
    # AAR's libraries for x86_64, the ABI the emulator runs. It asks for the
    # INTERNET permission, without which Android refuses an app any
    # socket, and is debuggable, so that run-as reaches its files: that is
    # how the ruby's lib/ruby, libexec, and include go into the app's files
    # folder, with a link for each line of outfit.links from its path there
    # to the library in the app's folder of native libraries, and bin/ruby
    # linked to the ruby's program, as an app puts the ruby
    # (RubyBuilder::Android), and how ruby/spec goes in and each launch's
    # files come out.
    #
    # The SDK's tools build the APK (aapt2 links its manifest, zipalign
    # aligns it, and apksigner signs it with a key made for the run) and
    # drive the emulator (adb), each unpacked from its pinned download
    # into the work folder, with an adb server and an emulator on ports of
    # their own, so that two checks on one computer don't meet.
    class Emulator
      # The app's package, and the library of its NativeActivity.
      PACKAGE = "#{RubyBuilder::Mobile::IDENTIFIER}.rubyspec".freeze
      LIBRARY = "rubyspecapp"

      # The ABI the emulator runs.
      ABI = "x86_64"

      # The app's folders, as the app sees them.
      DATA = "/data/user/0/#{PACKAGE}".freeze

      # Where adb puts a file for run-as to copy into the app's files.
      STAGE = "/data/local/tmp"

      # How long the emulator may take to boot, in seconds.
      BOOT_SECONDS = 600

      # The manifest of the APK, for the oldest Android the ruby runs on
      # and the newest API level that the APK is built for, +api+.
      def self.manifest(api)
        <<~XML
          <?xml version="1.0" encoding="utf-8"?>
          <manifest xmlns:android="http://schemas.android.com/apk/res/android" package="#{PACKAGE}" android:versionCode="1" android:versionName="1.0">
            <uses-sdk android:minSdkVersion="#{RubyBuilder::Mobile::ANDROID_API}" android:targetSdkVersion="#{api}" />
            <uses-permission android:name="android.permission.INTERNET" />
            <application android:label="RubySpec" android:hasCode="false" android:debuggable="true" android:extractNativeLibs="true">
              <activity android:name="android.app.NativeActivity" android:exported="true">
                <meta-data android:name="android.app.lib_name" android:value="#{LIBRARY}" />
                <intent-filter>
                  <action android:name="android.intent.action.MAIN" />
                  <category android:name="android.intent.category.LAUNCHER" />
                </intent-filter>
              </activity>
            </application>
          </manifest>
        XML
      end

      # The AVD's config.ini for the system image in the SDK's +image+
      # folder, relative to the SDK.
      def self.config(image)
        <<~INI
          avd.ini.encoding=UTF-8
          abi.type=#{ABI}
          hw.cpu.arch=#{ABI}
          hw.cpu.ncore=4
          hw.ramSize=4096
          disk.dataPartition.size=8G
          image.sysdir.1=#{image}/
          tag.id=default
          PlayStore.enabled=false
          hw.gpu.enabled=yes
          hw.gpu.mode=swiftshader_indirect
        INI
      end

      # The script run-as runs in the app's files folder once the files
      # are there: a link for each library of +links+ (outfit.links, for
      # every ABI) from its path under the app's Ruby to the folder of
      # native libraries +libraries+, bin/ruby linked to the ruby's
      # program, MSpec's temporary folders' parent, and the C API specs'
      # extensions given a time newer than the libraries the install wrote.
      def self.script(links, libraries, extensions)
        lines = links.lines(chomp: true).map { |line| line.split("\t") }.select { |abi, _, _| abi == ABI }.flat_map do |_, name, path|
          ["mkdir -p ruby/#{File.dirname(path)}", "ln -sf #{libraries}/#{name} ruby/#{path}"]
        end
        [
          "set -e",
          *lines,
          "mkdir -p ruby/bin #{DATA}/cache/rs",
          "ln -sf #{libraries}/#{RubyBuilder::Android::PROGRAM} ruby/bin/ruby",
          *extensions.map { |path| "touch #{path}" },
].map { |line| "#{line}\n" }.join
      end

      # The folder of native libraries of the APK installed at +apk+, as
      # pm path names it: lib/ABI beside it.
      def self.libraries(apk)
        File.join(File.dirname(apk.strip.delete_prefix("package:")), "lib", ABI)
      end

      # An Emulator of +image+, one of the images that +pins+
      # (inputs/phones.yml's android) lists, for the host +host+, whose
      # tools come from +builder+ (RubyBuilder, for the Android ruby: its
      # downloads, and its recipe's NDK) and unpack into +work+, with
      # commands run by +shell+ (Shell) and time read from +clock+ and
      # passed with +sleeper+.
      def initialize(shell:, builder:, work:, pins:, image:, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, sleeper: Kernel.method(:sleep))
        @shell = shell
        @builder = builder
        @work = work
        @pins = pins
        @image = image
        @clock = clock
        @sleeper = sleeper
      end

      # How a report names the emulator: the platform and the API level of
      # its image.
      def name
        "android API #{@image.fetch('api')}"
      end

      def folder
        "#{DATA}/files"
      end

      def specs
        "#{folder}/spec/ruby"
      end

      def ruby
        "#{folder}/ruby/bin/ruby"
      end

      def configuration
        []
      end

      def temporary(directory)
        "#{DATA}/cache/rs/#{directory}"
      end

      # Unpacks the tools, makes the APK from the ruby unpacked in the
      # folder +ruby+, boots the emulator, installs the APK, and puts the
      # ruby and ruby/spec from the folder +specs+ (ruby/ and mspec/) in
      # the app's files, with the C API specs' extensions compiled (CApi).
      def open(ruby, specs, version:)
        FileUtils.rm_rf(@work)
        FileUtils.mkdir_p(@work)
        unpack_tools
        apk = make_apk(ruby)
        boot
        adb("install", "-r", "-t", apk)
        deliver(ruby, specs, version)
      end

      # Stops the emulator and the adb server.
      def close
        return unless @emulator

        @shell.run(*adb_command("emu", "kill"), env:)
        @shell.finish(@emulator, 60)
        @shell.run(adb_path, "kill-server", env:)
      end

      def write(name, text)
        local = File.join(@work, "launch", name)
        FileUtils.mkdir_p(File.dirname(local))
        File.write(local, text)
        adb("push", local, "#{STAGE}/#{name}")
        app("cp #{STAGE}/#{name} #{folder}/#{name}")
      end

      def read(name)
        @shell.capture(*adb_command("shell", "run-as #{PACKAGE} cat #{folder}/#{name}"), env:)
      rescue Shell::Failure
        nil
      end

      # Starts the app's activity, the app stopped first, and waits for the
      # status its launch writes, while the app's process runs: one that
      # ended without writing it ended with a signal, which the log names.
      # The process is followed by its pid, read as the app starts, since
      # ruby/spec's examples of $0= and Process.setproctitle rename it.
      def launch(seconds)
        app("rm -f #{folder}/status")
        # Only the crash buffer, which #log reads: on Android 8.0's image,
        # clearing all of them fails with "failed to clear the 'main' log".
        adb("logcat", "-b", "crash", "-c")
        adb("shell", "am start -S -W -n #{PACKAGE}/android.app.NativeActivity")
        pid = @shell.capture(*adb_command("shell", "pidof #{PACKAGE} || true"), env:).split.first
        deadline = @clock.call + seconds
        until (status = exit_status)
          # The app may write its status and end after the read above.
          return exit_status unless pid && running?(pid)
          if @clock.call >= deadline
            adb("shell", "am force-stop #{PACKAGE}")
            return nil
          end
          @sleeper.call(2)
        end
        status
      end

      # The status the app's launch wrote, or nil until its line is whole.
      private def exit_status
        text = read("status")
        Integer(text) if text&.end_with?("\n")
      end

      # What the system logged of the app's crash since the launch, or nil.
      def log
        crash = @shell.capture(*adb_command("logcat", "-d", "-b", "crash"), env:)
        "The system logged:\n#{Phone.tail(crash)}" unless crash.strip.empty?
      end

      private def running?(pid)
        @shell.capture(*adb_command("shell", "test -d /proc/#{pid} && echo running || true"), env:).include?("running")
      end

      # Each tool, from its pinned download, where the steps below find it.
      private def unpack_tools
        tools = @pins.fetch("hosts").fetch(@builder.host.name)
        unzip(fetch(tools.fetch("emulator")), sdk)
        unzip(fetch(tools.fetch("platform-tools")), sdk)
        unzip(fetch(@image), File.join(sdk, image_folder, ".."))
        unzip(fetch(tools.fetch("build-tools")), File.join(@work, "build-tools"))
        unzip(fetch(@pins.fetch("platform")), File.join(@work, "platform"))
        FileUtils.mkdir_p(File.join(@work, "jre"))
        @shell.run("tar", "-xzf", fetch(tools.fetch("jre")), "-C", File.join(@work, "jre"), "--strip-components=1")
      end

      private def fetch(pin)
        @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      end

      private def unzip(zip, into)
        FileUtils.mkdir_p(into)
        @shell.run("unzip", "-q", "-o", zip, "-d", into)
      end

      private def sdk
        File.join(@work, "sdk")
      end

      # The image's folder in the SDK, where its zip's x86_64 folder goes.
      private def image_folder
        File.join("system-images", "android-#{@image.fetch('api')}", "default", ABI)
      end

      # The one folder a tool's zip unpacked in +folder+.
      private def tool(folder, *path)
        File.join(Dir.glob(File.join(@work, folder, "*")).first.to_s, *path)
      end

      # The APK, made in the work folder from the ruby in +ruby+.
      private def make_apk(ruby)
        apk = File.join(@work, "apk")
        libraries = File.join(apk, "lib", ABI)
        FileUtils.mkdir_p(libraries)
        @shell.run("unzip", "-q", "-o", File.join(ruby, "#{RubyBuilder::Mobile::PACKAGE}.aar"), "jni/#{ABI}/*", "-d", apk)
        FileUtils.mv(Dir.glob(File.join(apk, "jni", ABI, "*")), libraries)
        @shell.run(compiler, "-shared", "-fPIC", *headers(ruby), File.join(__dir__, "app.c"), "-L#{libraries}",
          "-l#{RubyBuilder::Mobile::SONAME}", "-landroid", "-Wl,-z,max-page-size=#{RubyBuilder::Android::PAGE}", "-o", File.join(libraries, "lib#{LIBRARY}.so"))
        File.write(File.join(apk, "AndroidManifest.xml"), Emulator.manifest(@pins.fetch("api")))
        linked = File.join(apk, "linked.apk")
        @shell.run(tool("build-tools", "aapt2"), "link", "-o", linked, "-I", tool("platform", "android.jar"), "--manifest",
          File.join(apk, "AndroidManifest.xml"))
        # aapt2 leaves resources.arsc stored, as Android 11 requires of an
        # app for API 30 or later, and Python adds the libraries to the
        # zip it wrote without touching it.
        @shell.run("python3", "-c", "import sys, zipfile\nwith zipfile.ZipFile(sys.argv[1], 'a', zipfile.ZIP_DEFLATED) as apk:\n" \
          "    [apk.write(path) for path in sys.argv[2:]]", linked, *Dir.glob("lib/#{ABI}/*", base: apk).sort, chdir: apk)
        aligned = File.join(apk, "aligned.apk")
        @shell.run(tool("build-tools", "zipalign"), "-P", "16", "-f", "4", linked, aligned)
        signed = File.join(apk, "#{PACKAGE}.apk")
        key, certificate = Emulator.signer(apk)
        @shell.run(File.join(@work, "jre", "bin", "java"), "-jar", tool("build-tools", "lib", "apksigner.jar"), "sign", "--key", key, "--cert",
          certificate, "--out", signed, aligned)
        signed
      end

      # A key and its certificate for apksigner, made in +folder+ as
      # PKCS #8 and DER: an elliptic curve's, which APK Signature Scheme v2
      # takes, and which only the run's own install reads.
      def self.signer(folder)
        key = OpenSSL::PKey::EC.generate("prime256v1")
        certificate = OpenSSL::X509::Certificate.new
        certificate.version = 2
        certificate.serial = 1
        certificate.subject = certificate.issuer = OpenSSL::X509::Name.new([["CN", "Outfit ruby-spec"]])
        certificate.public_key = key
        certificate.not_before = Time.now - 60
        certificate.not_after = Time.now + 86_400
        certificate.sign(key, "SHA256")
        paths = [File.join(folder, "key.pk8"), File.join(folder, "certificate.der")]
        File.binwrite(paths.first, key.private_to_der)
        File.binwrite(paths.last, certificate.to_der)
        paths
      end

      # The NDK's compiler for the ABI, which the Android ruby is built
      # with (RubyBuilder::Android#compiler), unpacked in the build's
      # folder, which a check on a computer that built no ruby makes first.
      private def compiler
        @compiler ||= begin
          FileUtils.mkdir_p(@builder.build_dir)
          @builder.recipe.compiler(target)
        end
      end

      private def target
        RubyBuilder::Mobile::PLATFORMS.fetch("android").targets.find { |each| each.abi == ABI }
      end

      # The include options for Ruby's headers in the ruby in +ruby+, with
      # the ABI's ruby/config.h: the ruby holds every ABI's.
      private def headers(ruby)
        headers = RubyBuilder.ruby_headers(ruby)
        ["-I#{headers}", "-I#{File.join(headers, target.ruby_platform)}"]
      end

      # Writes the AVD and starts the emulator, then waits for it to boot.
      private def boot
        avd = File.join(@work, "avd")
        FileUtils.mkdir_p(File.join(avd, "ruby-spec.avd"))
        File.write(File.join(avd, "ruby-spec.avd", "config.ini"), Emulator.config(image_folder))
        File.write(File.join(avd, "ruby-spec.ini"), "avd.ini.encoding=UTF-8\npath=#{File.join(avd, 'ruby-spec.avd')}\ntarget=android-#{@image.fetch('api')}\n")
        @port = Emulator.free_port
        @emulator = @shell.start(File.join(sdk, "emulator", "emulator"), "-avd", "ruby-spec", "-port", @port.to_s, "-no-window", "-no-audio",
          "-no-boot-anim", "-no-snapshot", "-gpu", "swiftshader_indirect", "-no-metrics", env:, out: File.join(@work, "emulator.log"))
        adb("wait-for-device")
        deadline = @clock.call + BOOT_SECONDS
        until @shell.capture(*adb_command("shell", "getprop sys.boot_completed"), env:).strip == "1"
          raise Shell::Failure, "the emulator didn't boot within #{BOOT_SECONDS} seconds (#{File.join(@work, 'emulator.log')})" if @clock.call >= deadline

          @sleeper.call(2)
        end
      end

      # The first even port from 5554 to 5584, the console ports adb looks
      # for emulators on, that is free with the one after it, which the
      # emulator's adb takes.
      def self.free_port(bind: -> (port) { TCPServer.new("127.0.0.1", port).close })
        (5554..5584).step(2).find do |port|
          [port, port + 1].each { |each| bind.call(each) }
        rescue SystemCallError
          false
        end or raise Shell::Failure, "no port from 5554 to 5585 is free for an emulator"
      end

      # What the SDK's tools read: where the SDK, the AVD, and their own
      # settings are, and the adb server's port, one of this run's own.
      private def env
        @env ||= {
          "ANDROID_HOME" => sdk,
          "ANDROID_SDK_ROOT" => sdk,
          "ANDROID_AVD_HOME" => File.join(@work, "avd"),
          "ANDROID_EMULATOR_HOME" => File.join(@work, "emulator-home"),
          "ANDROID_USER_HOME" => File.join(@work, "user-home"),
          "ANDROID_ADB_SERVER_PORT" => (@port + 1000).to_s,
        }
      end

      private def adb_path
        File.join(sdk, "platform-tools", "adb")
      end

      private def adb_command(*arguments)
        [adb_path, "-s", "emulator-#{@port}", *arguments]
      end

      private def adb(*)
        @shell.run(*adb_command(*), env:)
      end

      # Runs the shell's +command+ in the app's files folder, as the app.
      private def app(command)
        adb("shell", "run-as #{PACKAGE} sh -c '#{command}'")
      end

      # The ruby's lib/ruby, libexec, include, and outfit.links, and
      # ruby/spec with the C API specs' extensions, into the app's files,
      # through a tar that run-as unpacks there, in a folder the app's
      # first launch would make.
      private def deliver(ruby, specs, version)
        stage = File.join(@work, "stage")
        FileUtils.mkdir_p(File.join(stage, "ruby"))
        %w[lib libexec include].each { |each| FileUtils.cp_r(File.join(ruby, each), File.join(stage, "ruby", each)) }
        FileUtils.cp_r(specs, File.join(stage, "spec"))
        extensions = []
        CApi.new(File.join(stage, "spec"), version:, extension: "so").compile do |source, output|
          compile_extension(ruby, source, output)
          extensions << "spec/#{output.delete_prefix(File.join(stage, 'spec', ''))}"
        end
        libraries = Emulator.libraries(@shell.capture(*adb_command("shell", "pm path #{PACKAGE}"), env:))
        File.write(File.join(stage, "links.sh"), Emulator.script(File.read(File.join(ruby, RubyBuilder::Android::LINKS)), libraries, extensions))
        tar = File.join(@work, "stage.tar")
        @shell.run("tar", "-cf", tar, "-C", stage, ".")
        adb("push", tar, "#{STAGE}/ruby-spec.tar")
        # --no-same-owner, since Android 8.0's tar exits 1 when it can't
        # chown a file to the host's user, which the app, not being root,
        # can't do.
        app("mkdir -p #{folder} && cd #{folder} && tar -xf #{STAGE}/ruby-spec.tar --no-same-owner && sh links.sh")
      end

      # Compiles the C API spec +source+ into the shared library +output+,
      # linked against libruby.so, as an extension of the ruby is.
      private def compile_extension(ruby, source, output)
        @shell.run(compiler, "-shared", "-fPIC", "-O2", *headers(ruby), "-I#{File.dirname(source)}", source,
          "-L#{File.join(@work, 'apk', 'lib', ABI)}", "-l#{RubyBuilder::Mobile::SONAME}", "-Wl,-z,max-page-size=#{RubyBuilder::Android::PAGE}",
          "-o", output)
      end
    end
  end
end
