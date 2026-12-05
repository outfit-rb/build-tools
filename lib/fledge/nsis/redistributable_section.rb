# frozen_string_literal: true

require_relative "quoting"

module Fledge
  class Nsis
    # The part of a setup program that installs Microsoft's Visual C++
    # Redistributable for an app built with
    # <tt>windows { visual-c-runtime central }</tt>.
    class RedistributableSection # :nodoc:
      include Quoting

      # The section for the app named +app+, whose launcher looks for the
      # Visual C++ runtime DLLs +dlls+ in System32, and which downloads
      # the Redistributable from +url+.
      def initialize(dlls:, url:, app:)
        @dlls = dlls
        @url = url
        @app = app
      end

      # What runs before anything is installed: when the native System32
      # lacks one of the DLLs the launcher looks for, it downloads
      # Microsoft's Redistributable into the setup program's own temporary
      # folder ($PLUGINSDIR), with URLDownloadToFileW through the System
      # plug-in, runs it, which asks for an administrator itself, and looks
      # again. If one is still missing, the person chooses to abort, to
      # retry, or to install the app without it, whose launcher then names
      # it; a silent install aborts. Nothing for an app that needs no DLL.
      def lines
        return [] if @dlls.empty?

        [
          *missing_macro,
          "Section VisualCRuntime",
          "  fledge_visual_c_runtime:",
          "  !insertmacro FledgeMissingVisualCRuntime",
          "  ${If} $0 != \"\"",
          "    DetailPrint #{quote("Downloading Microsoft's Visual C++ Redistributable from #{@url}")}",
          "    InitPluginsDir",
          "    Delete \"#{installer}\"",
          "    System::Call 'urlmon::URLDownloadToFileW(p 0, w #{quote(@url)}, w \"#{installer}\", i 0, p 0) i .r1'",
          "    StrCpy $2 0",
          "    ClearErrors",
          "    FileOpen $3 \"#{installer}\" r",
          "    ${IfNot} ${Errors}",
          "      FileSeek $3 0 END $2",
          "      FileClose $3",
          "    ${EndIf}",
          "    ${If} $1 <> 0",
          "      DetailPrint \"The download failed (HRESULT $1)\"",
          "    ${ElseIf} $2 = 0",
          "      DetailPrint \"The download left no installer at #{installer}\"",
          "    ${Else}",
          *run,
          "    ${EndIf}",
          "    !insertmacro FledgeMissingVisualCRuntime",
          "    ${If} $0 != \"\"",
          "      MessageBox MB_ICONEXCLAMATION|MB_ABORTRETRYIGNORE #{message} " \
            "/SD IDABORT IDRETRY fledge_visual_c_runtime IDIGNORE fledge_visual_c_runtime_done",
          "      Abort",
          "    ${EndIf}",
          "  ${EndIf}",
          "  fledge_visual_c_runtime_done:",
          "SectionEnd",
          "",
        ]
      end

      # Runs the downloaded installer: quietly in a silent install, with
      # its progress bar otherwise.
      private def run
        exec = -> (mode) { "        ExecWait '\"#{installer}\" /install /#{mode} /norestart' $1" }
        [
          "      DetailPrint \"Installing Microsoft's Visual C++ Redistributable\"",
          "      ClearErrors",
          "      ${If} ${Silent}",
          exec.call("quiet"),
          "      ${Else}",
          exec.call("passive"),
          "      ${EndIf}",
          "      ${If} ${Errors}",
          "        DetailPrint \"The Redistributable's installer could not be started\"",
          "      ${Else}",
          "        DetailPrint \"Microsoft's Visual C++ Redistributable exited with $1\"",
          "      ${EndIf}",
        ]
      end

      # Where the download goes.
      private def installer
        "$PLUGINSDIR\\#{nsis(File.basename(@url))}"
      end

      # Sets $0 to the first of the Visual C++ runtime's DLLs the native
      # System32 lacks, or "" when it has them all: the files the launcher
      # looks for, where it looks. The setup program is 32-bit, so
      # Windows would show it SysWOW64 for System32; Sysnative is the
      # native folder's name to a 32-bit program (Microsoft's "File System
      # Redirector").
      private def missing_macro
        [
          "!macro FledgeMissingVisualCRuntime",
          "  StrCpy $0 \"\"",
          *@dlls.flat_map do |name|
            [
              "  ${If} $0 == \"\"",
              "  ${AndIfNot} ${FileExists} \"$WINDIR\\Sysnative\\#{nsis(name)}\"",
              "    StrCpy $0 #{quote(name)}",
              "  ${EndIf}",
            ]
          end,
          "!macroend",
          "",
        ]
      end

      # What the person reads when the Redistributable is still missing,
      # quoted as NSIS reads it, with the missing DLL's name from $0.
      private def message
        name = nsis(@app)
        "\"#{name} needs Microsoft's Visual C++ Redistributable, which this computer does not have ($WINDIR\\System32 has no $0) " \
          "and which could not be installed. Install it from #{@url} and choose Retry, or choose Ignore to " \
          "install #{name} without it, which then does not start until the Redistributable is installed.\""
      end
    end
  end
end
