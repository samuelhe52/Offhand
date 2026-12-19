!macro NSIS_HOOK_PREINSTALL
  ; Test the selected directory itself, including custom /D paths and junctions.
  ; Never replace the legacy app's DLLs or its generic uninstall.exe.
  IfFileExists "$INSTDIR\sayit.exe" sayit_destination_conflict
  IfFileExists "$INSTDIR\uninstall.exe" 0 sayit_destination_allowed
  IfFileExists "$INSTDIR\${MAINBINARYNAME}.exe" sayit_destination_allowed

  sayit_destination_conflict:
    MessageBox MB_OK|MB_ICONSTOP "Another installation uses this folder. Choose a separate folder for SayIt Local.$\r$\n此文件夹中已有其他安装。请为 SayIt Local 选择单独的文件夹。" /SD IDOK
    SetErrorLevel 2
    Abort
  sayit_destination_allowed:
!macroend
