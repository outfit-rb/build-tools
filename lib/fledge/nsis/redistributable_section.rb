# frozen_string_literal: true

require_relative "quoting"

module Fledge
  class Nsis
    # The part of a setup program that installs Microsoft's Visual C++
    # Redistributable for an app built with
    # <tt>windows { visual-c-runtime central }</tt>.
    class RedistributableSection # :nodoc:
      include Quoting

      # The subject of the certificate Microsoft signs its Visual C++
      # Redistributable with, as CertNameToStrW writes it in X.500 form: the
      # publisher an MSIX package names for Microsoft's framework packages
      # too (Msix::VISUAL_C_RUNTIME).
      SIGNER = "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"

      # The section for the app named +app+, whose launcher looks for the
      # Visual C++ runtime DLLs +dlls+ in System32, and which downloads
      # the Redistributable from +url+ and runs it only when +signer+ signed
      # it. Only a test gives another signer: it needs a file every
      # computer carries signed, and Microsoft Corporation's signature is
      # on none of those.
      def initialize(dlls:, url:, app:, signer: SIGNER)
        @dlls = dlls
        @url = url
        @app = app
        @signer = signer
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
          *signed_macro,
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
          "      !insertmacro FledgeMicrosoftSigned \"#{installer}\"",
          "      ${If} $4 != \"\"",
          "        DetailPrint \"The download is not Microsoft's signed Redistributable ($4), so it was deleted and not run\"",
          "        Delete \"#{installer}\"",
          "      ${Else}",
          *run,
          "      ${EndIf}",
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

      # Runs the downloaded installer, once it has passed the check: quietly in a silent install, with
      # its progress bar otherwise.
      private def run
        exec = -> (mode) { "          ExecWait '\"#{installer}\" /install /#{mode} /norestart' $1" }
        [
          "        DetailPrint \"Installing Microsoft's Visual C++ Redistributable\"",
          "        ClearErrors",
          "        ${If} ${Silent}",
          exec.call("quiet"),
          "        ${Else}",
          exec.call("passive"),
          "        ${EndIf}",
          "        ${If} ${Errors}",
          "          DetailPrint \"The Redistributable's installer could not be started\"",
          "        ${Else}",
          "          DetailPrint \"Microsoft's Visual C++ Redistributable exited with $1\"",
          "        ${EndIf}",
        ]
      end

      # Sets $4 to "" when the file +file+ names carries a valid
      # Authenticode signature whose signer is the one the section
      # expects, and otherwise to why not, through Windows' own check,
      # WinVerifyTrust, which any user may call, with the System
      # plug-in. The structures are laid
      # out as wintrust.h and wincrypt.h declare them for the 32-bit
      # setup program: WINTRUST_FILE_INFO, then WINTRUST_DATA with no UI,
      # no revocation check (WTD_REVOKE_NONE, WTD_REVOCATION_CHECK_NONE),
      # and URLs from the cache alone (WTD_CACHE_ONLY_URL_RETRIEVAL),
      # since revocation lists would be a network call beyond the
      # download; the signer's certificate is CRYPT_PROVIDER_SGNR's first
      # CRYPT_PROVIDER_CERT, and its subject the CERT_NAME_BLOB 48 bytes
      # into its CERT_INFO. The comparison is case-sensitive (S==), as
      # the subject is. What WinVerifyTrust opened (WTD_STATEACTION_VERIFY)
      # is closed (WTD_STATEACTION_CLOSE) either way.
      private def signed_macro
        [
          "!macro FledgeMicrosoftSigned file",
          "  StrCpy $4 \"\"",
          "  System::Call '*(&w1024 \"${file}\") p .r5'",
          "  System::Call '*(i 16, p r5, p 0, p 0) p .r6'",
          "  System::Call '*(&g16 \"{00AAC56B-CD44-11d0-8CC2-00C04FC295EE}\") p .r7'",
          "  System::Call '*(i 52, p 0, p 0, i 2, i 0, i 1, p r6, i 1, p 0, p 0, i 0x1010, i 0, p 0) p .r8'",
          "  System::Call 'wintrust::WinVerifyTrust(p -1, p r7, p r8) i .r9'",
          "  ${If} $9 = 0",
          "    System::Call '*$8(i, p, p, i, i, i, p, i, p .r9)'",
          "    System::Call 'wintrust::WTHelperProvDataFromStateData(p r9) p .r9'",
          "    System::Call 'wintrust::WTHelperGetProvSignerFromChain(p r9, i 0, i 0, i 0) p .r9'",
          "    System::Call '*$9(i, i, i, i, p .r9)'",
          "    System::Call '*$9(i, p .r9)'",
          "    System::Call '*$9(i, p, i, p .r9)'",
          "    IntOp $9 $9 + 48",
          "    System::Call 'crypt32::CertNameToStrW(i 1, p r9, i 0x2000003, w .r9, i 1024)'",
          "    ${IfNot} $9 S== #{quote(@signer)}",
          "      StrCpy $4 \"signed by $9\"",
          "    ${EndIf}",
          "  ${Else}",
          "    IntFmt $9 \"0x%08X\" $9",
          "    StrCpy $4 \"WinVerifyTrust found no valid signature: $9\"",
          "  ${EndIf}",
          "  System::Call '*$8(i, p, p, i, i, i, p, i 2)'",
          "  System::Call 'wintrust::WinVerifyTrust(p -1, p r7, p r8)'",
          "  System::Free $8",
          "  System::Free $7",
          "  System::Free $6",
          "  System::Free $5",
          "!macroend",
          "",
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
