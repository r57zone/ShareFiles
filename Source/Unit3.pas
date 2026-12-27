unit Unit3;

interface

uses
  Windows, Messages, SysUtils, Variants, Classes, Graphics, Controls, Forms,
  Dialogs, StdCtrls, ExtCtrls, IniFiles, Menus, ShlObj;

// Settings window
// Окно настроек
type
  TSettingsForm = class(TForm)
    PathReceiveFilesLbl: TLabel;
    PathEdt: TEdit;
    SelectFolderBtn: TButton;
    PortLbl: TLabel;
    AllowIPLB: TListBox;
    ReceiveAllowIPsLbl: TLabel;
    PortEdt: TEdit;
    PopupMenu1: TPopupMenu;
    AddBtn: TMenuItem;
    EditBtn: TMenuItem;
    Line: TMenuItem;
    RemBtn: TMenuItem;
    OkBtn: TButton;
    CancelBtn: TButton;
    TrayCB: TCheckBox;
    TrayLbl: TLabel;
    ChecksumCB: TCheckBox;
    ChecksumLbl: TLabel;
    procedure CancelBtnClick(Sender: TObject);
    procedure OkBtnClick(Sender: TObject);
    procedure AllowIPLBMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure AddBtnClick(Sender: TObject);
    procedure EditBtnClick(Sender: TObject);
    procedure RemBtnClick(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure TrayLblClick(Sender: TObject);
    procedure ChecksumLblClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure SelectFolderBtnClick(Sender: TObject);
  private
    { Private declarations }
  public
    { Public declarations }
  end;

var
  SettingsForm: TSettingsForm;

implementation

uses Unit1;

{$R *.dfm}

// Close without saving
// Закрыть без сохранения
procedure TSettingsForm.CancelBtnClick(Sender: TObject);
begin
  Close;
end;

// Save the settings and apply them
// Сохранить и применить настройки
procedure TSettingsForm.OkBtnClick(Sender: TObject);
var
  Ini: TIniFile; NewPort: integer;
begin
  NewPort:=StrToIntDef(PortEdt.Text, 5371);
  if (NewPort < 1) or (NewPort > 65535) then NewPort:=5371;
  Ini:=TIniFile.Create(ExtractFilePath(ParamStr(0)) + 'Setup.ini');
  Ini.WriteString('Main', 'Path', PathEdt.Text);
  SavePath:=PathEdt.Text;
  Ini.WriteString('Main', 'IPsWithoutRequest', StringReplace(AllowIPLB.Items.Text, #13#10, ';', [rfReplaceAll]));
  AllowIPs.Text:=AllowIPLB.Items.Text;
  Ini.WriteInteger('Main', 'Port', NewPort);
  MinimizeToTray:=TrayCB.Checked;
  Ini.WriteBool('Main', 'MinimizeToTray', MinimizeToTray);
  UseChecksum:=ChecksumCB.Checked;
  Ini.WriteBool('Main', 'Checksum', UseChecksum);
  Ini.Free;
  // The new port is applied immediately
  // Новый порт применяется сразу
  if NewPort <> ListenPort then begin
    ListenPort:=NewPort;
    Main.StartListener;
  end;
  Close;
end;

procedure TSettingsForm.AllowIPLBMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbRight then
    PopupMenu1.Popup(Mouse.CursorPos.X, Mouse.CursorPos.Y);
end;

procedure TSettingsForm.AddBtnClick(Sender: TObject);
var
  IPAddress: string;
begin
  if (InputQuery(Caption, IDS_ENTER_IP, IPAddress)) and (Trim(IPAddress) <> '') then
    AllowIPLB.Items.Add(IPAddress);
end;

procedure TSettingsForm.EditBtnClick(Sender: TObject);
var
  IPAddress: string;
begin
  if AllowIPLB.ItemIndex = -1 then Exit;
  AllowIPLB.Items.Strings[AllowIPLB.ItemIndex]:=InputBox(Caption, IDS_ENTER_IP, AllowIPLB.Items.Strings[AllowIPLB.ItemIndex]);
end;

procedure TSettingsForm.RemBtnClick(Sender: TObject);
begin
  if AllowIPLB.ItemIndex = -1 then Exit;
  AllowIPLB.Items.Delete(AllowIPLB.ItemIndex);
end;

procedure TSettingsForm.FormShow(Sender: TObject);
begin
  AllowIPLB.Items.Text:=AllowIPs.Text;
  PathEdt.Text:=SavePath;
  PortEdt.Text:=IntToStr(ListenPort);
  TrayCB.Checked:=MinimizeToTray;
  ChecksumCB.Checked:=UseChecksum;
end;

procedure TSettingsForm.FormCreate(Sender: TObject);
begin
  SetWindowLong(PortEdt.Handle, GWL_STYLE, GetWindowLong(PortEdt.Handle, GWL_STYLE) or ES_NUMBER);
  PortEdt.Text:=IntToStr(ListenPort);
  Caption:=Main.SettingsBtn.Caption;
  OkBtn.Caption:=IDS_OK;
  CancelBtn.Caption:=IDS_CANCEL;
  AddBtn.Caption:=IDS_ADD;
  EditBtn.Caption:=IDS_EDIT;
  RemBtn.Caption:=IDS_REMOVE;
  PathReceiveFilesLbl.Caption:=IDS_FOLDER_RECEIVING_FILES;
  PortLbl.Caption:=IDS_PORT;
  ReceiveAllowIPsLbl.Caption:=IDS_IPS_WITHOUT_ASKING;
  TrayLbl.Caption:=IDS_MINIMIZE_TO_TRAY;
  ChecksumLbl.Caption:=IDS_CHECKSUM;
end;

function BrowseFolderDialog(Title: PChar): string;
var
  TitleName: string;
  lpItemid: pItemIdList;
  BrowseInfo: TBrowseInfo;
  DisplayName: array[0..MAX_PATH] of Char;
  TempPath: array[0..MAX_PATH] of Char;
begin
  FillChar(BrowseInfo, SizeOf(TBrowseInfo), #0);
  BrowseInfo.hwndOwner:=GetDesktopWindow;
  BrowseInfo.pSzDisplayName:=@DisplayName;
  TitleName:=Title;
  BrowseInfo.lpSzTitle:=PChar(TitleName);
  BrowseInfo.ulFlags:=BIF_NEWDIALOGSTYLE;
  //BrowseInfo.ulFlags:=BIF_RETURNONLYFSDIRS;
  lpItemId:=shBrowseForFolder(BrowseInfo);
  if lpItemId <> nil then begin
    shGetPathFromIdList(lpItemId, TempPath);
    Result:=TempPath;
    GlobalFreePtr(lpItemId);
  end;
end;

procedure TSettingsForm.SelectFolderBtnClick(Sender: TObject);
var
  TempPath: string;
begin
  TempPath:=BrowseFolderDialog(PChar(IDS_SELECT_FOLDER));
  if TempPath = '' then Exit;
  if TempPath[Length(TempPath)] <> '\' then TempPath:=TempPath + '\';
  PathEdt.Text:=TempPath;
end;

// A click on the label toggles its check box
// Щелчок по подписи переключает её флажок
procedure TSettingsForm.TrayLblClick(Sender: TObject);
begin
  TrayCB.Checked:=not TrayCB.Checked;
end;

procedure TSettingsForm.ChecksumLblClick(Sender: TObject);
begin
  ChecksumCB.Checked:=not ChecksumCB.Checked;
end;

end.
