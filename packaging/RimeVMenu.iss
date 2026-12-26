; Wenshu full-runtime installer. Program and user data stay separate.
#ifndef MyAppVersion
  #define MyAppVersion "1.1.4"
#endif
#define MyStageDir "..\stage\WenshuIME-" + MyAppVersion
[Setup]
AppId={{A1CD6F04-3B62-4D10-B0AE-3021165FBD69}
AppName=文枢输入法
AppVersion={#MyAppVersion}
AppPublisher=文枢
DefaultDirName={autopf}\Wenshu
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
OutputDir=..\out
OutputBaseFilename=WenshuIME-Setup-{#MyAppVersion}
Compression=lzma2/normal
SolidCompression=no
UninstallDisplayName=文枢输入法
UninstallDisplayIcon={app}\brand.ico
VersionInfoVersion={#MyAppVersion}.0
CloseApplications=no
[Languages]
Name: "default"; MessagesFile: "compiler:Default.isl"
[Files]
; Payload stays inside the admin-only program directory: never elevate scripts from a user-writable temp dir.
Source: "{#MyStageDir}\*"; DestDir: "{app}\payload"; Flags: recursesubdirs createallsubdirs deleteafterinstall
[UninstallDelete]
; Leftover only when an upgrade aborted mid-way; the normal flow already deleted it.
Type: filesandordirs; Name: "{app}\payload"

[Icons]
Name: "{autoprograms}\文枢输入法\文枢设置"; Filename: "{app}\VMenuSettings.exe"; Parameters: "--rime ""{userappdata}\Wenshu"" --mutex WenshuVMenuSettingsGui --show"
Name: "{autoprograms}\文枢输入法\SayIt 语音配置"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\sayit\配置SayIt.ps1"" -Action Open"; Check: WantSayIt
Name: "{autoprograms}\文枢输入法\卸载文枢（保留用户数据）"; Filename: "{uninstallexe}"
[Code]
var
  FeaturePage, VoicePage: TWizardPage;
  Choices: TNewCheckListBox;
  OpenVoice, SkipVoice: TNewRadioButton;

procedure AddText(Page: TWizardPage; const Text: String; Top, Height: Integer);
var L: TNewStaticText;
begin
  L := TNewStaticText.Create(Page); L.Parent := Page.Surface;
  L.Left := 0; L.Top := ScaleY(Top); L.Width := Page.SurfaceWidth;
  L.Height := ScaleY(Height); L.AutoSize := False; L.WordWrap := True; L.Caption := Text;
end;
function WantSayIt(): Boolean;
begin Result := Choices.Checked[0]; end;
function WantOrb(): Boolean;
begin Result := WantSayIt() and Choices.Checked[1]; end;
procedure InitializeWizard();
begin
  FeaturePage := CreateCustomPage(wpWelcome, '文枢功能与安装配置', '文枢输入法、智能候选词与 SayIt 语音输入');
  AddText(FeaturePage, '文枢：独立品牌与设置中心；内置 Rime 输入引擎与 Windows TSF 集成。核心运行时、GPT2 候选模型与神经预测模型随包自包含安装，无需另行安装其他输入法运行库。升级保留用户词库与个性配置。', 0, 64);
  Choices := TNewCheckListBox.Create(FeaturePage); Choices.Parent := FeaturePage.Surface;
  Choices.Left := 0; Choices.Top := ScaleY(70); Choices.Width := FeaturePage.SurfaceWidth;
  Choices.Height := FeaturePage.SurfaceHeight - ScaleY(76);
  Choices.AddCheckBox('安装 SayIt v2.2.7 语音输入', '官方独立应用；模型、API、音频设备在 SayIt 中管理', 0, True, True, False, True, nil);
  Choices.AddCheckBox('启用 SayIt 原生悬浮球', '替代旧语音悬浮球；首次运行仍需完成 SayIt 的模型或 API 配置', 0, True, True, False, True, nil);
  VoicePage := CreateCustomPage(wpReady, 'SayIt 语音输入配置', '安装完成后是否立即进入 SayIt 配置？');
  AddText(VoicePage, '可在 SayIt 中选择本地模型、下载模型或配置云端 API、API Key、麦克风和识别参数。文枢设置中心提供状态摘要与打开入口。云服务可能收费；本安装包不含语音模型。', 0, 76);
  OpenVoice := TNewRadioButton.Create(VoicePage); OpenVoice.Parent := VoicePage.Surface;
  OpenVoice.Top := ScaleY(90); OpenVoice.Width := VoicePage.SurfaceWidth;
  OpenVoice.Caption := '是，安装完成后打开 SayIt 配置'; OpenVoice.Checked := True;
  SkipVoice := TNewRadioButton.Create(VoicePage); SkipVoice.Parent := VoicePage.Surface;
  SkipVoice.Top := ScaleY(124); SkipVoice.Width := VoicePage.SurfaceWidth;
  SkipVoice.Caption := '否，稍后从文枢设置中心打开';
end;
function ShouldSkipPage(PageID: Integer): Boolean;
begin Result := (PageID = VoicePage.ID) and not WantSayIt(); end;
procedure RunChecked(const FileName, Params, WorkDir: String; AsUser: Boolean);
var Code: Integer; Launched: Boolean;
begin
  Code := -1;
  if AsUser then Launched := ExecAsOriginalUser(FileName, Params, WorkDir, SW_HIDE, ewWaitUntilTerminated, Code)
  else Launched := Exec(FileName, Params, WorkDir, SW_HIDE, ewWaitUntilTerminated, Code);
  if not Launched or (Code <> 0) then RaiseException(Format('安装步骤失败（退出码 %d）：%s。请查看安装日志，不应将本次视为安装成功。', [Code, FileName]));
end;
procedure StartUser(const FileName, Params, WorkDir: String);
var Code: Integer;
begin
  if not ExecAsOriginalUser(FileName, Params, WorkDir, SW_HIDE, ewNoWait, Code) then
    RaiseException('启动失败：' + FileName);
end;
procedure CurStepChanged(CurStep: TSetupStep);
var Payload, PS, ProgramDir, UserDir, Args: String;
begin
  if CurStep <> ssPostInstall then exit;
  Payload := ExpandConstant('{app}\payload');
  ProgramDir := ExpandConstant('{app}'); UserDir := ExpandConstant('{userappdata}\Wenshu');
  PS := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  WizardForm.StatusLabel.Caption := '正在注册文枢 TSF、合并用户配置并部署候选词模型…';
  Args := '-NoProfile -ExecutionPolicy Bypass -File "' + Payload + '\install.ps1" -Upgrade -SkipSayIt -SkipOrb -NoLaunch';
  RunChecked(PS, Args, Payload, False);
  if WantSayIt() then begin
    WizardForm.StatusLabel.Caption := '正在安装 SayIt v2.2.7…';
    RunChecked(Payload + '\sayit\SayIt_2.2.7_x64-setup.exe', '/S', Payload, True);
    RegWriteDWordValue(HKCU, 'Software\Wenshu\IME', 'SayItEnabled', 1);
  end;
  if WantOrb() then begin
    RunChecked(PS, '-NoProfile -ExecutionPolicy Bypass -File "' + ProgramDir + '\sayit\配置SayIt.ps1" -Action EnableOrb -NoOpen', ProgramDir, True);
  end;
  { 旧语音方案的遗留文件随升级清掉（脚本内部容错，失败只记录不阻断）。 }
  RunChecked(PS, '-NoProfile -ExecutionPolicy Bypass -File "' + Payload + '\PurgeLegacyVoice.ps1" -ProgramDir "' + ProgramDir + '"', Payload, False);
  StartUser(ProgramDir + '\WenshuServer.exe', '', ProgramDir);
  StartUser(ProgramDir + '\wenshu-tray.exe', '', ProgramDir);
  StartUser(ProgramDir + '\VMenuSettings.exe', '--rime "' + UserDir + '" --mutex WenshuVMenuSettingsGui', ProgramDir);
  if WantSayIt() and OpenVoice.Checked then
    StartUser(PS, '-NoProfile -ExecutionPolicy Bypass -File "' + ProgramDir + '\sayit\配置SayIt.ps1" -Action Open', ProgramDir);
end;
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var Code: Integer; PS, Script: String;
begin
  if CurUninstallStep = usUninstall then begin
    PS := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'); Script := ExpandConstant('{app}\uninstall.ps1');
    if not Exec(PS, '-NoProfile -ExecutionPolicy Bypass -File "' + Script + '"', ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      RaiseException('文枢注销失败，已保留程序文件；请关闭使用输入法的应用后重试。');
  end;
end;
