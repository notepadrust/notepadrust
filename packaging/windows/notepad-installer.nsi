; NotepadRust Windows installer (packaging/windows/notepad-installer.nsi).
;
; Builds Notepad_<version>_x64-setup.exe. The file layout, behavior and
; visual design are described in packaging/windows/README.md; the page
; implementations live in installer-ui.nsh and the helpers in utils.nsh
; (both included below).
;
; Expected defines (set by the packaging script):
;   VERSION            the release version, e.g. 0.1.0-dev.74
;   DISPLAYVERSION     the display string (same, without the leading v)
;   MAINBINPATH        the directory holding the built notepad.exe and
;                      notepad-updater.exe
;   ICON               the application icon (.ico)
;   OUTFILE            the installer output path
;   HOMEPAGE           the project URL

Unicode true
; x86-unicode stub carrying an x64 payload: the Windows NSIS package
; ships no amd64 stubs, and the standard distribution's x86 stub runs
; everywhere this product can (the arch guard below refuses anything
; but 64-bit Windows, and SetRegView 64 with $PROGRAMFILES64 handle
; the 64-bit view from the 32-bit stub).
SetCompressor /SOLID lzma
ManifestDPIAware true
ManifestDPIAwareness PerMonitorV2
RequestExecutionLevel admin

!define PRODUCTNAME       "Notepad"
!define MANUFACTURER      "notepadrust contributors"
!define HOMEPAGEURL       "${HOMEPAGE}"
!define VENDORKEY         "Software\notepadrust\Notepad"
!define UNINSTKEY         "Software\Microsoft\Windows\CurrentVersion\Uninstall\Notepad"
!define DATADIR           "notepadrust"

; The product's identity for every "$(^Name)" reference (captions,
; language strings): without a Name directive NSIS falls back to its
; literal default "Name" and the installer introduces itself as
; "Name Setup".
Name "${PRODUCTNAME}"

; Exact titlebar text for both wizard surfaces: the defaults
; ('$(^Name) Setup' / '$(^Name) Uninstall') render with a trailing
; space, and the release smoke compares the passive run's title.
Caption "${PRODUCTNAME} Setup"
UninstallCaption "${PRODUCTNAME} Uninstall"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!include "installer-ui.nsh"
!include "utils.nsh"

; makensis compiles relative paths against the directory of this
; script, so the caller passes OUTFILE (and ICON and MAINBINPATH)
; relative to packaging\windows.
OutFile "${OUTFILE}"

!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"

; The framework's own chrome is replaced by the custom surface.
!define MUI_CUSTOMFUNCTION_GUIINIT NotepadGuiInit
!define MUI_CUSTOMFUNCTION_UNGUIINIT un.NotepadGuiInit
!define MUI_ABORTWARNING

; Pages. The main page decides fresh/upgrade/reinstall and guards
; downgrades, and carries the desktop-shortcut choice; INSTFILES
; carries the styled progress surface; the finish page is the Modern
; UI's own - every control on it is created with its dialog and paints
; on every platform, which the hand-built finish page never managed
; after the auto-advance.
!define MUI_FINISHPAGE_RUN "$INSTDIR\notepad.exe"
!define MUI_FINISHPAGE_RUN_TEXT "$(NotepadLaunch)"
!define MUI_FINISHPAGE_TITLE "$(NotepadInstalledTitle)"
!define MUI_FINISHPAGE_TEXT "$(NotepadInstalledBody)"
!define MUI_FINISHPAGE_BUTTON "$(NotepadFinish)"
Page custom NotepadPageMain NotepadPageMainLeave
!define MUI_PAGE_CUSTOMFUNCTION_SHOW NotepadPageProgressShow
!insertmacro MUI_PAGE_INSTFILES
!define MUI_PAGE_CUSTOMFUNCTION_PRE NotepadPageFinishPre
!insertmacro MUI_PAGE_FINISH

; The uninstaller's finish reads its own strings: the defines are read
; when the page function is generated, so they are re-set between the
; two insertions.
!undef MUI_FINISHPAGE_TITLE
!undef MUI_FINISHPAGE_TEXT
!define MUI_FINISHPAGE_TITLE "$(NotepadUninstalledTitle)"
!define MUI_FINISHPAGE_TEXT "$(NotepadUninstalledBody)"
!define MUI_UNPAGE_CUSTOMFUNCTION_PRE un.NotepadPageFinishPre
!insertmacro MUI_UNPAGE_FINISH

; Passive runs have no finish page to click: their auto-close contract
; skips the page here, before its modal loop can wait for a click.
Function NotepadPageFinishPre
  ${If} $NotepadPassive == "1"
    Abort
  ${EndIf}
FunctionEnd

; Uninstaller pages. The Modern UI's own confirm and finish pages book
; the journey's ends; INSTFILES carries the styled progress surface.
!define MUI_PAGE_CUSTOMFUNCTION_SHOW un.NotepadPageProgressShow
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

; ---------------------------------------------------------------------------
; Shared session setup (installer and uninstaller).
; ---------------------------------------------------------------------------

!macro NotepadSessionInit UN
  SetShellVarContext all
  SetRegView 64
  Call ${UN}NotepadLoadTheme
  Call ${UN}NotepadApplyWindowTheme
  Call ${UN}NotepadSizeWindow
!macroend

Function NotepadGuiInit
  !insertmacro NotepadSessionInit ""
FunctionEnd

Function un.NotepadGuiInit
  !insertmacro NotepadSessionInit "un."
FunctionEnd

; ---------------------------------------------------------------------------
; Uninstaller initialization: the shell context and registry view must
; match the installer's writes before anything reads them, and the
; confirm page names the version it is about to remove.
; ---------------------------------------------------------------------------

Function un.onInit
  SetShellVarContext all
  SetRegView 64
  StrCpy $NotepadOldVersion ""
  ReadRegStr $NotepadOldVersion SHCTX "${UNINSTKEY}" "DisplayVersion"
FunctionEnd

; ---------------------------------------------------------------------------
; Installer initialization: the arch guard, the command-line switches,
; the install directory, and the existing-installation detection.
; ---------------------------------------------------------------------------

Function .onInit
  ; This build targets 64-bit Windows; refusing here beats a confusing
  ; failure later (error level 216 matches the convention).
  ${Unless} ${IsNativeAMD64}
    MessageBox MB_ICONSTOP "$(NotepadWrongArch)"
    SetErrorLevel 216
    Abort
  ${EndUnless}

  StrCpy $NotepadPassive 0
  StrCpy $NotepadUpdate 0
  StrCpy $NotepadNoShortcuts 0
  StrCpy $NotepadRelaunch 0
  StrCpy $NotepadRelaunchArgs ""
  StrCpy $NotepadLaunchApp 0
  StrCpy $NotepadDesktopShortcut 0
  ; Passive and silent runs take the Open With registration (the main
  ; page's checkbox default); an interactive run overwrites this from the
  ; checkbox, and /NS declines it with the shortcuts.
  StrCpy $NotepadOpenWith 1
  StrCpy $NotepadNote 0

  ClearErrors
  ${GetOptions} $CMDLINE "/P" $R0
  ${Unless} ${Errors}
    StrCpy $NotepadPassive 1
  ${EndUnless}
  ClearErrors
  ${GetOptions} $CMDLINE "/NS" $R0
  ${Unless} ${Errors}
    StrCpy $NotepadNoShortcuts 1
  ${EndUnless}
  ClearErrors
  ${GetOptions} $CMDLINE "/UPDATE" $R0
  ${Unless} ${Errors}
    StrCpy $NotepadUpdate 1
    ; The updater drives the experience; no prompts, no finish page.
    StrCpy $NotepadPassive 1
  ${EndUnless}
  ClearErrors
  ${GetOptions} $CMDLINE "/R" $R0
  ${Unless} ${Errors}
    StrCpy $NotepadRelaunch 1
  ${EndUnless}
  ClearErrors
  ${GetOptions} $CMDLINE "/ARGS" $R0
  ${Unless} ${Errors}
    StrCpy $NotepadRelaunchArgs "$R0"
  ${EndUnless}

  ; Passive runs (including the updater's /UPDATE) close on their own
  ; when the INSTFILES page completes: the styled surface has no Next
  ; button for anyone to click.
  ${If} $NotepadPassive == "1"
    SetAutoClose true
  ${EndIf}

  SetShellVarContext all
  SetRegView 64

  ; The install location: NSIS fills $INSTDIR from the /D= command
  ; line before .onInit runs, so a location the caller chose is kept;
  ; a run without one falls back to the default location, or to the
  ; previous installation's location.
  ${If} $INSTDIR == ""
    StrCpy $INSTDIR "$PROGRAMFILES64\Notepad"
    ReadRegStr $R0 SHCTX "${VENDORKEY}" ""
    ${If} $R0 != ""
      StrCpy $INSTDIR "$R0"
    ${EndIf}
  ${EndIf}

  ; The existing installation's version, and this build's relation to
  ; it: "" fresh, 0 same, 1 newer installed than this build is an
  ; upgrade, -1 this build would be a downgrade.
  StrCpy $NotepadOldVersion ""
  ReadRegStr $NotepadOldVersion SHCTX "${UNINSTKEY}" "DisplayVersion"
  ${If} $NotepadOldVersion != ""
    ${NotepadCompareVersions} "${VERSION}" "$NotepadOldVersion" $NotepadCompare
  ${Else}
    StrCpy $NotepadCompare ""
  ${EndIf}

  ; Downgrade refusal for silent and passive runs lives at the top of
  ; the install section, not here: an Abort inside .onInit silently
  ; drops the error level (NSIS honors SetErrorLevel only from
  ; section scope), and the release smoke suite and the updater's
  ; /UPDATE flow both depend on the refusal's exit code. Interactive
  ; runs are stopped by the main page's disabled button and its leave
  ; guard before any file is touched either way.
FunctionEnd

; A failed installation reports what happened and leaves the previous
; installation untouched (the registry is only written after the files
; land).
Function .onInstFailed
  ; The downgrade refusal already told the user (or the log) why this
  ; run ended.
  ${If} $NotepadCompare == "-1"
    Return
  ${EndIf}
  GetErrorLevel $R9
  ; The log goes visible with the failure: the message box explains,
  ; the details behind it show where it went wrong. The details list
  ; hangs off NSIS's id-less inner dialog, not off the outer window.
  Call NotepadFindInnerDialog
  Pop $0
  GetDlgItem $0 $0 1016
  ShowWindow $0 ${SW_SHOW}
  MessageBox MB_ICONEXCLAMATION "$(NotepadFailed)"
FunctionEnd

Function .onInstSuccess
  ; The updater's relaunch: passive run with /R restarts the app,
  ; forwarding /ARGS to it (the updater passes --updated).
  ${If} $NotepadRelaunch == "1"
    ${If} $NotepadRelaunchArgs != ""
      Exec '"$INSTDIR\notepad.exe" $NotepadRelaunchArgs'
    ${Else}
      Exec '"$INSTDIR\notepad.exe"'
    ${EndIf}
  ${EndIf}
FunctionEnd

; ---------------------------------------------------------------------------
; The installation section.
; ---------------------------------------------------------------------------

Section "Install" SecInstall
  ; The page hook's paint lands while the page is still being shown;
  ; a synchronous repaint of the inner dialog now that it is on screen
  ; is what actually puts the styled surface, the rail, the title and
  ; the footer on it. The erase colors are the palette everywhere, so
  ; the repaint cannot regress to the fallback gray.
  ${Unless} ${Silent}
    System::Call "user32::RedrawWindow(p $NotepadInner, i 0, p 0, i 0x0185) i ." ; RDW_INVALIDATE|RDW_ERASE|RDW_ALLCHILDREN|RDW_UPDATENOW
  ${EndUnless}

  ; Downgrades refuse here before any file change: silent and passive
  ; runs (including the in-app updater's /UPDATE) exit with the
  ; matching error level, which an Abort inside .onInit cannot do.
  ${If} $NotepadCompare == "-1"
    ${If} ${Silent}
      DetailPrint "$(NotepadDowngradeSilent)"
      SetErrorLevel 165
      Abort
    ${EndIf}
    ${If} $NotepadPassive == "1"
      MessageBox MB_ICONSTOP "$(NotepadStatusDowngrade)"
      SetErrorLevel 165
      Abort
    ${EndIf}
  ${EndIf}

  ; A running Notepad would lock the binaries: close it through the
  ; Restart Manager (it only ever matches the product's own images).
  ${NotepadAppRunning} "${NOTEPAD_MAIN_IMAGE}" $0
  ${If} $0 > 0
    ${If} ${Silent}
      ${NotepadAppShutdown} "${NOTEPAD_MAIN_IMAGE}"
    ${Else}
      MessageBox MB_OKCANCEL|MB_ICONEXCLAMATION "$(NotepadAppRunning)" IDOK notepad_running_ok IDCANCEL notepad_running_stop
      notepad_running_ok:
      ${NotepadAppShutdown} "${NOTEPAD_MAIN_IMAGE}"
      Goto notepad_running_done
      notepad_running_stop:
      Abort
      notepad_running_done:
    ${EndIf}
  ${EndIf}
  ${NotepadAppRunning} "${NOTEPAD_UPDATER_IMAGE}" $0
  ${If} $0 > 0
    ${NotepadAppShutdown} "${NOTEPAD_UPDATER_IMAGE}"
  ${EndIf}

  SetOutPath "$INSTDIR"
  File "${MAINBINPATH}\notepad.exe"
  File "${MAINBINPATH}\notepad-updater.exe"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  ; The registry is written only after the files landed, so a failed
  ; copy never leaves a half-registered installation behind.
  ${NotepadInstallSize} $0
  WriteRegStr   SHCTX "${UNINSTKEY}" "DisplayName"     "${PRODUCTNAME}"
  WriteRegStr   SHCTX "${UNINSTKEY}" "DisplayVersion"  "${VERSION}"
  WriteRegStr   SHCTX "${UNINSTKEY}" "Publisher"       "${MANUFACTURER}"
  WriteRegStr   SHCTX "${UNINSTKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr   SHCTX "${UNINSTKEY}" "DisplayIcon"     "$INSTDIR\notepad.exe"
  WriteRegStr   SHCTX "${UNINSTKEY}" "UninstallString" "$INSTDIR\uninstall.exe"
  WriteRegStr   SHCTX "${UNINSTKEY}" "URLInfoAbout"    "${HOMEPAGEURL}"
  WriteRegDWORD SHCTX "${UNINSTKEY}" "NoModify"        1
  WriteRegDWORD SHCTX "${UNINSTKEY}" "NoRepair"        1
  WriteRegDWORD SHCTX "${UNINSTKEY}" "EstimatedSize"   $0
  WriteRegStr   SHCTX "${VENDORKEY}"  ""               "$INSTDIR"

  ; The Start Menu shortcut unless the caller declined it.
  ${If} $NotepadNoShortcuts == "0"
    CreateShortcut "$SMPROGRAMS\Notepad.lnk" "$INSTDIR\notepad.exe"
  ${EndIf}
  ; Passive and silent runs create the desktop shortcut themselves; the
  ; interactive finish page asks instead. /NS declines it either way.
  ${If} $NotepadPassive == "1"
  ${AndIf} $NotepadNoShortcuts == "0"
    CreateShortcut "$DESKTOP\Notepad.lnk" "$INSTDIR\notepad.exe"
  ${EndIf}

  ; The Open With registration, when the reader (or a passive run)
  ; opted in and /NS declined nothing: only additions to the Open With
  ; lists, never a default association.
  ${If} $NotepadOpenWith == "1"
  ${AndIf} $NotepadNoShortcuts == "0"
    !insertmacro NotepadOpenWithAdd
  ${EndIf}

  ; The section re-asserts the styled footer: NSIS re-labeled the
  ; forward control and disabled Cancel while the work ran.
  ${Unless} ${Silent}
    !insertmacro NotepadProgressFooterDone ""
  ${EndUnless}

  ${NotepadRefreshIcons}
SectionEnd

; ---------------------------------------------------------------------------
; The uninstall section.
; ---------------------------------------------------------------------------

Section "Uninstall"
  ; See SecInstall: the styled surface repaints now that the page is
  ; actually on screen.
  ${Unless} ${Silent}
    System::Call "user32::RedrawWindow(p $NotepadInner, i 0, p 0, i 0x0185) i ." ; RDW_INVALIDATE|RDW_ERASE|RDW_ALLCHILDREN|RDW_UPDATENOW
  ${EndUnless}

  ; The silent uninstall never initializes the UI, so the GUI-init
  ; callback that sets these for interactive runs never runs: the
  ; uninstall key and the all-users shortcuts live under the shell
  ; context and registry view the installer wrote them in, so the
  ; section sets them itself (idempotent for interactive runs).
  SetShellVarContext all
  SetRegView 64

  ${NotepadUnAppRunning} "${NOTEPAD_MAIN_IMAGE}" $0
  ${If} $0 > 0
    ${If} ${Silent}
      ${NotepadUnAppShutdown} "${NOTEPAD_MAIN_IMAGE}"
    ${Else}
      MessageBox MB_OKCANCEL|MB_ICONEXCLAMATION "$(NotepadAppRunning)" IDOK notepad_un_ok IDCANCEL notepad_un_stop
      notepad_un_ok:
      ${NotepadUnAppShutdown} "${NOTEPAD_MAIN_IMAGE}"
      Goto notepad_un_done
      notepad_un_stop:
      Abort
      notepad_un_done:
    ${EndIf}
  ${EndIf}

  Delete "$INSTDIR\notepad.exe"
  Delete "$INSTDIR\notepad-updater.exe"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"

  ; Shortcuts: the Start Menu entry always; the desktop entry only when
  ; it points at this installation.
  Delete "$SMPROGRAMS\Notepad.lnk"
  ${If} ${FileExists} "$DESKTOP\Notepad.lnk"
    ${NotepadUnShortcutTargets} "$DESKTOP\Notepad.lnk" "$INSTDIR\notepad.exe" $0
    ${If} $0 == "1"
      Delete "$DESKTOP\Notepad.lnk"
    ${EndIf}
  ${EndIf}

  DeleteRegKey SHCTX "${UNINSTKEY}"
  DeleteRegKey /ifempty SHCTX "${VENDORKEY}"

  ; The Open With entries this installation may have written: our own
  ; ProgID, the Applications tree entry, and every extension's Open With
  ; value. Removing unwritten values and keys is harmless.
  !insertmacro NotepadOpenWithRemove

  ; The data directories survive an uninstall: the Modern UI confirm
  ; page carries no data checkbox, and the uninstaller never deletes
  ; the user's settings on its own. A wrapper that wants the data gone
  ; removes the directories after the uninstall returns.


  ${Unless} ${Silent}
    !insertmacro NotepadProgressFooterDone "un."
  ${EndUnless}

  ${NotepadRefreshIcons}
SectionEnd
