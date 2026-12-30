; The Windows installer for Out of the Cradle. scripts/build_windows.sh compiles it (makensis runs on
; a Mac) with:  -DPKG_DIR=<the package folder>  -DOUT_FILE=<setup .exe>  -DICON=<.ico>  -DVERSION=<b<N>>
;
; It installs for the current user only, so Windows never asks for an administrator password.
Unicode true
!include "MUI2.nsh"
!include "FileFunc.nsh"

!define NAME "Out of the Cradle"
!define LAUNCHER "Out of the Cradle.exe"
!define UNINSTALLER "Uninstall.exe"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\OutOfTheCradle"
; ⛔ THE INSTALL FOLDER IS FIXED, AND SET AGAIN AT EVERY START. Updating and uninstalling both delete
; this whole folder, so it must never be one that holds anything else. There is no page to choose it,
; and .onInit / un.onInit override a folder given on the command line. The game's own files (saves,
; settings) are elsewhere and are never touched.
!define FOLDER "$LOCALAPPDATA\Programs\Out of the Cradle"
; Where the installed game is moved just before it is deleted.
!define OLD_FOLDER "${FOLDER}.old"

Name "${NAME}"
OutFile "${OUT_FILE}"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "${NAME} ${VERSION}"

!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_FINISHPAGE_RUN "$INSTDIR\${LAUNCHER}"
!define MUI_FINISHPAGE_RUN_TEXT "Play ${NAME}"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; Deletes the installed game, waiting for the player to close it.
; ⛔ RENAME FIRST, DELETE SECOND. Windows refuses to rename a folder while a program in it is running,
; so the rename is the check, and Cancel leaves the installed game whole. RMDir /r is no check: it
; deletes every file that is not locked, the uninstaller included, and only then reports a failure.
!macro REMOVE_GAME
  ; A program's current folder counts as in use, and that includes this one.
  SetOutPath "$TEMP"
  remove_game:
    ; Left behind if an earlier run was interrupted; the rename cannot succeed while it exists.
    RMDir /r "${OLD_FOLDER}"
    IfFileExists "$INSTDIR\*.*" 0 game_removed
    ClearErrors
    Rename "$INSTDIR" "${OLD_FOLDER}"
    IfErrors 0 game_moved
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "${NAME} is still running, or its folder is open. Close it, then choose Retry." /SD IDCANCEL IDRETRY remove_game
    Abort
  game_moved:
    RMDir /r "${OLD_FOLDER}"
  game_removed:
!macroend

Function .onInit
  StrCpy $INSTDIR "${FOLDER}"
FunctionEnd

Function un.onInit
  StrCpy $INSTDIR "${FOLDER}"
FunctionEnd

Section
  !insertmacro REMOVE_GAME
  SetOutPath "$INSTDIR"
  File /r "${PKG_DIR}/*"
  File "/oname=icon.ico" "${ICON}"
  WriteUninstaller "$INSTDIR\${UNINSTALLER}"
  CreateShortcut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\${LAUNCHER}" "" "$INSTDIR\icon.ico"
  CreateShortcut "$DESKTOP\${NAME}.lnk" "$INSTDIR\${LAUNCHER}" "" "$INSTDIR\icon.ico"

  ; The entry in Windows Settings > Apps.
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\icon.ico"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\${UNINSTALLER}"'
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "EstimatedSize" "$0"
SectionEnd

Section "Uninstall"
  !insertmacro REMOVE_GAME
  Delete "$SMPROGRAMS\${NAME}.lnk"
  Delete "$DESKTOP\${NAME}.lnk"
  DeleteRegKey HKCU "${UNINSTALL_KEY}"
SectionEnd
