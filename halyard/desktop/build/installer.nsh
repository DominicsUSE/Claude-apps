; Halyard installer hooks (electron-builder NSIS include).
; Installs the privileged service that owns the tunnel and the firewall.
; The desktop app itself runs unprivileged and talks to it over a named pipe.

!macro customInstall
  ; Optional deployment config (control plane URL + pinned list-signing keys)
  ; shipped next to the installer by whoever runs the network.
  ; $APPDATA is C:\ProgramData in the all-users context. Delete first: an
  ; overwritten file would keep its old owner, and the service only trusts a
  ; halyard.json owned by SYSTEM or Administrators.
  SetShellVarContext all
  IfFileExists "$INSTDIR\resources\daemon\halyard.json" 0 +4
    CreateDirectory "$APPDATA\Halyard"
    Delete "$APPDATA\Halyard\halyard.json"
    CopyFiles /SILENT "$INSTDIR\resources\daemon\halyard.json" "$APPDATA\Halyard\halyard.json"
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
