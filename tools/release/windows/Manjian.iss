; Manjian Windows x64 preview. Keep the AppId for in-place upgrades.
[Setup]
AppId={{40A54AFC-1971-461F-B720-DB56691317C4}
AppName=漫笺
AppVersion={#AppVersion}
AppPublisher=Manjian
DefaultDirName={localappdata}\Programs\Manjian
DefaultGroupName=漫笺
UsePreviousAppDir=yes
DisableProgramGroupPage=yes
AllowNoIcons=yes
PrivilegesRequired=lowest
SetupArchitecture=x64
ArchitecturesAllowed=x64compatible and not arm64
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
AppMutex=Local\Manjian.ComicNotes.Window
RestartApplications=no
UninstallDisplayName=漫笺 (Manjian)
UninstallDisplayIcon={app}\manjian.exe
SetupIconFile=..\..\..\apps\comicnotes\windows\runner\resources\app_icon.ico
VersionInfoVersion={#WindowsVersion}
VersionInfoDescription=Manjian Windows Installer
Compression=lzma2
SolidCompression=yes
WizardStyle=modern dynamic

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "zhHans"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"

[Files]
Source: "{#BundleDir}\manjian.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#BundleDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs; Excludes: "*.pdb,*.dmp"
Source: "{#BundleDir}\licenses\*"; DestDir: "{app}\licenses"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{group}\漫笺"; Filename: "{app}\manjian.exe"; WorkingDir: "{app}"
