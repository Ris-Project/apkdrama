; Skrip installer Windows ApexDrama (Inno Setup 6)
; Dipanggil oleh tool/package_windows.ps1:
;   ISCC.exe /DAppVersion=1.0.2 tool\windows_installer.iss
; Hasil: dist/ApexDrama-<versi>-windows-x64-setup.exe (penamaan sesuai
; konvensi filter aset Windows update_service: mengandung windows-x64).

#define MyAppName "ApexDrama"
#define MyAppExe "apexduanju.exe"
#define MyAppPublisher "Ris-Project"
#define MyAppURL "https://github.com/Ris-Project/apkdrama"

#ifndef AppVersion
#define AppVersion "0.0.0"
#endif

[Setup]
AppId={{7E1A2C64-5B3D-4E8F-9A21-3F6C8D0B5A77}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppPublisher={#MyAppName}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExe}
OutputDir=..\dist
OutputBaseFilename=ApexDrama-{#AppVersion}-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
MinVersion=10.0
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\windows\runner\resources\app_icon.ico
; Aplikasi membawa runtime lengkap/direktori data sendiri, instal ulang tanpa residu
UsePreviousAppDir=yes

[Tasks]
Name: "desktopicon"; Description: "Buat pintasan desktop"; \
  GroupDescription: "Tugas tambahan:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; \
  DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"
Name: "{group}\Hapus instalasi {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"; \
  Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExe}"; Description: "Jalankan {#MyAppName}"; \
  Flags: nowait postinstall skipifsilent
