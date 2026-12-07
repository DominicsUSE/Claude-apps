; Halyard installer hooks (electron-builder NSIS include).
; Installs the privileged service that owns the tunnel and the firewall.
; The desktop app itself runs unprivileged and talks to it over a named pipe.

!macro customInstall
  ; Optional deployment config (control plane URL + pinned list-signing keys)
  ; shipped next to the installer by whoever runs the network.
  ; The service copies it: it first secures C:\ProgramData\Halyard (which an
  ; ordinary user could have created, or made a junction, beforehand), then
  ; writes the file fresh. The service only trusts a halyard.json that only
  ; SYSTEM and Administrators can write.
  IfFileExists "$INSTDIR\resources\daemon\halyard.json" 0 +5
    nsExec::ExecToLog '"$INSTDIR\resources\daemon\halyardd.exe" install-config "$INSTDIR\resources\daemon\halyard.json"'
    Pop $0
    StrCmp $0 "0" +2
      MessageBox MB_ICONSTOP "The network's configuration (halyard.json) could not be installed (code $0)."
  nsExec::ExecToLog '"$INSTDIR\resources\daemon\halyardd.exe" install'
  Pop $0
  StrCmp $0 "0" +2
    MessageBox MB_ICONSTOP "The Halyard service could not be installed (code $0). The app will not be able to connect."
!macroend

!macro customUnInstall
  ; Stops the tunnel, removes firewall rules and both services.
  nsExec::ExecToLog '"$INSTDIR\resources\daemon\halyardd.exe" uninstall'
  Pop $0
!macroend
