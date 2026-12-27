unit Unit1;

// Main window. All network and file work happens in the threads of uTransfer;
// this unit only starts them and displays their state.
// Главное окно. Вся работа с сетью и файлами идёт в потоках модуля uTransfer;
// этот модуль только запускает их и показывает их состояние.

interface

uses
  Windows, Messages, SysUtils, Variants, Classes, Graphics, Controls, Forms,
  Dialogs, StdCtrls, ComCtrls, ShellAPI, ExtCtrls, IniFiles, Menus, ShlObj, WinSock,
  uFiles, uTransfer, uTray;

type
  // Files passed with -f that wait to be sent
  // Файлы, переданные с -f и ожидающие отправки
  TSendRequest = class
  public
    Address: string; // empty: the selected computer / пусто: выбранный компьютер
    Paths: TWideStringArray;
  end;

  TMain = class(TForm)
    ProgressBar: TProgressBar;
    StatusBar: TStatusBar;
    DragAndDropImage: TImage;
    MainMenu: TMainMenu;
    ConsBtn: TMenuItem;
    ExitBtn: TMenuItem;
    HelpBtn: TMenuItem;
    AboutBtn: TMenuItem;
    ConSelBtn: TMenuItem;
    Line: TMenuItem;
    FileBtn: TMenuItem;
    SettingsBtn: TMenuItem;
    Line2: TMenuItem;
    AbortBtn: TMenuItem;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure AboutBtnClick(Sender: TObject);
    procedure ExitBtnClick(Sender: TObject);
    procedure ConSelBtnClick(Sender: TObject);
    procedure SettingsBtnClick(Sender: TObject);
    procedure AbortBtnClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
  protected
    procedure WMDropFiles(var Msg: TMessage); message WM_DROPFILES;
    procedure WMCopyData(var Msg: TMessage); message WM_COPYDATA;
    procedure WMTrayIcon(var Msg: TMessage); message WM_TRAYICON;
    procedure WMSysCommand(var Msg: TWMSysCommand); message WM_SYSCOMMAND;
    procedure WMQueryEndSession(var Msg: TWMQueryEndSession); message WM_QUERYENDSESSION;
    procedure WMEndSession(var Msg: TWMEndSession); message WM_ENDSESSION;
  private
    FListener: TListenerThread;
    FSend: TSendThread;
    FReceive: TReceiveThread;
    FRejects: TList;     // short-lived "busy" answers / краткоживущие ответы "занято"
    FTimer: TTimer;
    FAsking: Boolean;
    FHidden: Boolean;    // the window is in the tray / окно свёрнуто в трей
    FAllowClose: Boolean; // really exit / действительно выйти
    FTrayTip: string;
    FTrayMenu: TPopupMenu;
    FBarHint: THintWindow; // percentage over the progress bar / проценты над полосой прогресса
    FBarHintText: string;
    FQueue: TList;       // TSendRequest
    FQueueBusy: Boolean; // the computer is being selected / идёт выбор компьютера
    FQueueTick: Cardinal; // end of the last transfer / конец последней передачи
    FAboutOpen: Boolean;
    FSpeedTick: Cardinal;
    FSpeedBytes: Int64;
    FSpeed: Double;      // bytes per second / байт в секунду
    procedure CreateTrayMenu;
    procedure QueueSend(const Address: string; const Paths: TWideStringArray);
    procedure ProcessQueue;
    procedure ClearQueue;
    procedure BeginSend(const Address: string; const Paths: TWideStringArray);
    function TrayHint: string;
    procedure UpdateTray(Action: TTrayAction; const BalloonText: string = '');
    procedure TimerTick(Sender: TObject);
    procedure AcceptConnections;
    procedure AskPermission;
    procedure ShowProgress(const Status: TTransferStatus; Sending: Boolean);
    procedure ShowResult(const Status: TTransferStatus; Sending: Boolean);
    procedure UpdateBarHint;
    procedure ResetSpeed;
    procedure SetStatus(const S: string);
  public
    procedure DefaultHandler(var Message); override;
    procedure AppShow;
    procedure AppHide;
    procedure StartListener;
    procedure StartSending(const Paths: TWideStringArray);
  end;

var
  Main: TMain;
  SavePath, CurAddress: string;
  AddressBook: string;
  AllowIPs: TStringList;
  ListenPort: Integer;
  ServerEnabled: Boolean;
  MinimizeToTray: Boolean;
  UseChecksum: Boolean;

  // Translation
  // Перевод
  IDS_ENTER_IP, IDS_ENTER_NAME, IDS_CONNECT, IDS_ALLOW_CONNECTION, IDS_NOT_ALLOW_RECEIVE_FILES,
  IDS_FAIL_CONNECT, IDS_CONNECTION_LOST, IDS_SENDING_FILES, IDS_SENDING_FILES_ABORTED,
  IDS_RECEIVING_FILES, IDS_RECEIVING_FILES_ABORTED, IDS_SUCCESS_RECEIVED_FILES,
  IDS_SUCCESS_SENT_FILES: string;

  IDS_SCANNING, IDS_WAITING, IDS_BUSY, IDS_DISK_ERROR, IDS_INCOMPLETE,
  IDS_TRANSFER_ERROR, IDS_PORT_UNAVAILABLE, IDS_MB_PER_SEC,
  IDS_MINIMIZE_TO_TRAY,
  IDS_CHECKSUM: string;

  IDS_NAME, IDS_IP_ADDRESS, IDS_ADD, IDS_EDIT, IDS_REMOVE, IDS_SELECT, IDS_CANCEL,
  IDS_SELECT_FOLDER, IDS_FOLDER_RECEIVING_FILES, IDS_PORT, IDS_IPS_WITHOUT_ASKING, IDS_OK: string;

  IDS_ABOUT_TITLE, IDS_LAST_UPDATE: string;

implementation

uses Unit2, Unit3;

{$R *.dfm}
{$R DragAndDrop.res}

const
  DefaultPort = 5371;
  CopyDataFiles = $53465331; // files from a second instance / файлы от второй копии

type
  PWideArgs = ^TWideArgs;
  TWideArgs = array[0..$FFFF] of PWideChar;

var
  MsgTaskbarCreated, MsgShowWindow: UINT;

function GetUserDefaultUILanguage: LANGID; stdcall; external 'kernel32.dll';
function SplitCommandLineW(CmdLine: PWideChar; var Count: Integer): PWideArgs; stdcall;
  external 'shell32.dll' name 'CommandLineToArgvW';

// Full path of a file or folder given on the command line
// Полный путь к файлу или папке из командной строки
function FullPathW(const Path: WideString): WideString;
var
  Buf: array[0..4095] of WideChar;
  FilePart: PWideChar;
  S: WideString;
  Len: DWORD;
begin
  S:=Path;
  // "D:\" in quotes arrives as D:" / "D:\" в кавычках приходит как D:"
  if (S <> '') and (S[Length(S)] = '"') then
    S[Length(S)]:='\';
  if (Length(S) = 2) and (S[2] = ':') then
    S:=S + '\';
  Len:=GetFullPathNameW(PWideChar(S), Length(Buf), Buf, FilePart);
  if (Len > 0) and (Len < DWORD(Length(Buf))) then
    SetString(Result, PWideChar(@Buf[0]), Len)
  else
    Result:=S;
end;

procedure AddString(var List: TWideStringArray; const S: WideString);
begin
  SetLength(List, Length(List) + 1);
  List[High(List)]:=S;
end;

// Command line in Unicode (ParamStr would damage such file names)
// Командная строка в Unicode (ParamStr исказил бы такие имена файлов)
procedure ReadCommandLine(var DebugMode: Integer; var Address, LangFile: string;
  var Files: TWideStringArray);
var
  Args: PWideArgs;
  Count, i: Integer;
  S: WideString;
  InFiles: Boolean;

  function Next: string;
  begin
    Result:='';
    if i + 1 < Count then begin
      Inc(i);
      Result:=Args^[i];
    end;
  end;

begin
  Args:=SplitCommandLineW(GetCommandLineW, Count);
  if Args = nil then
    Exit;
  InFiles:=False;
  i:=1; // 0 is the program itself / 0 - сама программа
  while i < Count do begin
    S:=Args^[i];
    if S = '-f' then // files and folders to send / файлы и папки для отправки
      InFiles:=True
    else if S = '-debug' then begin
      InFiles:=False;
      DebugMode:=StrToIntDef(Next, 0);
    end else if S = '-d' then begin // destination address / адрес получателя
      InFiles:=False;
      Address:=Next;
    end else if S = '-lang' then begin
      InFiles:=False;
      LangFile:=Next;
    end else if InFiles and (S <> '') then
      AddString(Files, FullPathW(S));
    Inc(i);
  end;
  LocalFree(HLOCAL(Args));
end;

// Main window of the instance that is already running. It may still be starting
// Главное окно уже запущенной копии. Возможно, она ещё запускается
function FindRunningWindow(Own: HWND): HWND;
var
  Attempt: Integer;
begin
  for Attempt:=1 to 50 do begin
    Result:=FindWindow('TMain', 'ShareFiles');
    while (Result <> 0) and (Result = Own) do
      Result:=FindWindowEx(0, Result, 'TMain', 'ShareFiles');
    if Result <> 0 then
      Exit;
    Sleep(100);
  end;
  Result:=0;
end;

// Hand the files over to the running instance: address and paths, separated by #0
// Передаёт файлы запущенной копии: адрес и пути, разделённые #0
procedure PassToRunning(Target, Own: HWND; const Address: string; const Paths: TWideStringArray);
var
  Data: TCopyDataStruct;
  S: WideString;
  i: Integer;
begin
  S:=WideString(Address) + WideChar(0);
  for i:=0 to High(Paths) do
    S:=S + Paths[i] + WideChar(0);
  Data.dwData:=CopyDataFiles;
  Data.cbData:=Length(S) * SizeOf(WideChar);
  Data.lpData:=PWideChar(S);
  SendMessage(Target, WM_COPYDATA, Own, LPARAM(@Data));
end;

// Language of the user interface (if several languages are installed)
// Язык интерфейса пользователя (если в системе установлено несколько языков)
function GetLocaleInformation(Flag: Integer): string;
var
  pcLCA: array [0..63] of Char;
begin
  if GetLocaleInfo((DWORD(SORT_DEFAULT) shl 16) or Word(GetUserDefaultUILanguage), Flag, pcLCA, Length(pcLCA)) <= 0 then
    pcLCA[0]:=#0;
  Result:=pcLCA;
end;

// Desktop folder, default target for received files
// Рабочий стол - папка для приёма по умолчанию
function GetDesktopPath: string;
var
  Path: array[0..MAX_PATH] of Char;
begin
  SHGetSpecialFolderPath(0, Path, CSIDL_DESKTOPDIRECTORY, False);
  Result:=StrPas(Path);
end;

// Parameters, settings, translation, server start
// Параметры запуска, настройки, перевод, запуск сервера
procedure TMain.FormCreate(Sender: TObject);
var
  Ini: TIniFile;
  i, DebugMode: Integer;
  Other: HWND;
  Files: TWideStringArray;
  Address, AppFilePath, SystemLang, LangFileName, ForceLangFile: string;

  function Tr(const Key, Default: string): string;
  begin
    Result:=UTF8ToAnsi(Ini.ReadString('Main', Key, Default));
  end;

begin
  DebugMode:=-1;
  ReadCommandLine(DebugMode, Address, ForceLangFile, Files);
  if Address <> '' then // default destination address / адрес получателя по умолчанию
    CurAddress:=Address;
  FQueue:=TList.Create; // before the window can be found / до того, как окно можно найти

  // Only one instance. A mutex is used because searching for the window alone
  // could also find our own one, which already exists at this point
  // Только один экземпляр программы. Используется мьютекс, так как поиск окна
  // мог бы найти и наше собственное, которое в этот момент уже создано
  if DebugMode = -1 then begin
    CreateMutex(nil, False, 'ShareFiles_SingleInstance');
    if GetLastError = ERROR_ALREADY_EXISTS then begin
      Other:=FindRunningWindow(Handle);
      if Other <> 0 then begin
        if Length(Files) > 0 then
          PassToRunning(Other, Handle, Address, Files)
        else begin
          // The running instance may be hidden in the tray
          // Запущенная копия может быть свёрнута в трей
          SendMessage(Other, MsgShowWindow, 0, 0);
          SetForegroundWindow(Other);
        end;
      end;
      Halt;
    end;
  end;

  Caption:='ShareFiles';
  if DebugMode = 0 then
    Caption:=Caption + ' - Server'
  else if DebugMode <> -1 then
    Caption:=Caption + ' - Client';
  Application.Title:=Caption;
  AppFilePath:=ExtractFilePath(ParamStr(0));

  // Settings / Настройки
  Ini:=TIniFile.Create(AppFilePath + 'Setup.ini');
  ListenPort:=Ini.ReadInteger('Main', 'Port', DefaultPort);
  AddressBook:=Ini.ReadString('Main', 'AddressBook', '');
  MinimizeToTray:=Ini.ReadBool('Main', 'MinimizeToTray', False);
  UseChecksum:=Ini.ReadBool('Main', 'Checksum', False);
  AllowIPs:=TStringList.Create;
  AllowIPs.Text:=StringReplace(Ini.ReadString('Main', 'IPsWithoutRequest', ''), ';', #13#10, [rfReplaceAll]);
  SavePath:=Ini.ReadString('Main', 'Path', '');
  if Trim(SavePath) = '' then
    SavePath:=GetDesktopPath + '\';
  Ini.Free;

  if DebugMode <> -1 then
  begin
    FormStyle:=fsStayOnTop;
    Position:=poDesigned;
    Top:=Screen.Height div 2 - Height div 2;
    if DebugMode = 0 then
      Left:=Screen.Width div 2
    else
      Left:=Screen.Width div 2 - Width;
  end;

  // Translation / Перевод
  SystemLang:=GetLocaleInformation(LOCALE_SENGLANGUAGE);
  if Pos('Chinese', SystemLang) > 0 then
  begin
    if Pos('Traditional', SystemLang) > 0 then
      SystemLang:='Chinese (Traditional)'
    else
      SystemLang:='Chinese (Simplified)';
  end
  else if Pos('Spanish', SystemLang) > 0 then
    SystemLang:='Spanish'
  else if Pos('Portuguese', SystemLang) > 0 then
    SystemLang:='Portuguese';

  if ForceLangFile <> '' then
    SystemLang:=ForceLangFile;
  LangFileName:=SystemLang + '.ini';

  if not FileExists(AppFilePath + 'Languages\' + LangFileName) then
    LangFileName:='English.ini';
  Ini:=TIniFile.Create(AppFilePath + 'Languages\' + LangFileName);

  FileBtn.Caption:=Tr('FILE', 'File');
  SettingsBtn.Caption:=Tr('SETTINGS', 'Settings');
  ExitBtn.Caption:=Tr('EXIT', 'Exit');
  ConsBtn.Caption:=Tr('CONNECTIONS', 'Connections');
  ConSelBtn.Caption:=Tr('SELECT', 'Select');
  AbortBtn.Caption:=Tr('ABORT', 'Cancel transfer');
  HelpBtn.Caption:=Tr('HELP', 'Help');
  IDS_ABOUT_TITLE:=Tr('ABOUT_TITLE', 'About...');
  AboutBtn.Caption:=IDS_ABOUT_TITLE;

  IDS_CONNECT:=Tr('CONNECT', 'Connecting');
  IDS_ALLOW_CONNECTION:=Tr('ALLOW_CONNECTION', 'Accept files from %s (%s)?');
  IDS_NOT_ALLOW_RECEIVE_FILES:=Tr('NOT_ALLOW_RECEIVE_FILES', 'The recipient declined the transfer');
  IDS_FAIL_CONNECT:=Tr('FAIL_CONNECT', 'Could not connect');
  IDS_CONNECTION_LOST:=Tr('CONNECTION_LOST', 'Connection lost');
  IDS_SENDING_FILES:=Tr('SENDING_FILES', 'Sending files: %d of %d, %d%%');
  IDS_SENDING_FILES_ABORTED:=Tr('SENDING_FILES_ABORTED', 'Sending cancelled');
  IDS_RECEIVING_FILES:=Tr('RECEIVING_FILES', 'Receiving files: %d of %d, file %d%%');
  IDS_RECEIVING_FILES_ABORTED:=Tr('RECEIVING_FILES_ABORTED', 'Receiving cancelled');
  IDS_SUCCESS_RECEIVED_FILES:=Tr('SUCCESS_RECEIVED_FILES', 'All files received successfully');
  IDS_SUCCESS_SENT_FILES:=Tr('SUCCESS_SENT_FILES', 'All files sent successfully');

  IDS_SCANNING:=Tr('SCANNING', 'Preparing file list...');
  IDS_WAITING:=Tr('WAITING', 'Waiting for confirmation...');
  IDS_BUSY:=Tr('BUSY', 'Another transfer is already in progress');
  IDS_DISK_ERROR:=Tr('DISK_ERROR', 'Write error on the receiver (disk full?)');
  IDS_INCOMPLETE:=Tr('INCOMPLETE', 'Completed with errors, not transferred: %d');
  IDS_TRANSFER_ERROR:=Tr('TRANSFER_ERROR', 'Transfer error');
  IDS_PORT_UNAVAILABLE:=Tr('PORT_UNAVAILABLE', 'Port %d is not available');

  IDS_MB_PER_SEC:=Tr('MB_PER_SEC', 'MB/s');

  IDS_MINIMIZE_TO_TRAY:=Tr('MINIMIZE_TO_TRAY', 'Minimize the application to the notification area (tray)');
  IDS_CHECKSUM:=Tr('CHECKSUM', 'Verify sent files with a checksum (CRC32)');

  IDS_NAME:=Tr('NAME', 'Name');
  IDS_IP_ADDRESS:=Tr('IP_ADDRESS', 'IP address');
  IDS_ENTER_NAME:=Tr('ENTER_NAME', 'Enter name:');
  IDS_ENTER_IP:=Tr('ENTER_IP', 'Enter IP address:');
  IDS_ADD:=Tr('ADD', 'Add');
  IDS_EDIT:=Tr('EDIT', 'Edit');
  IDS_REMOVE:=Tr('REMOVE', 'Remove');
  IDS_SELECT:=Tr('SELECT', 'Select');
  IDS_CANCEL:=Tr('CANCEL', 'Cancel');

  IDS_SELECT_FOLDER:=Tr('SELECT_FOLDER', 'Select folder');
  IDS_FOLDER_RECEIVING_FILES:=Tr('FOLDER_RECEIVING_FILES', 'Folder for received files:');
  IDS_PORT:=Tr('PORT', 'Port:');
  IDS_IPS_WITHOUT_ASKING:=Tr('IPS_WITHOUT_ASKING', 'Accept without asking from these IPs:');
  IDS_OK:=Tr('OK', 'OK');

  IDS_LAST_UPDATE:=Tr('LAST_UPDATE', 'Last updated:');
  Ini.Free;

  FRejects:=TList.Create;
  FTimer:=TTimer.Create(Self);
  FTimer.Interval:=100;
  FTimer.OnTimer:=TimerTick;

  ServerEnabled:=DebugMode <> 1;
  StartListener;

  DragAcceptFiles(Handle, True);
  FBarHint:=THintWindow.Create(Self);
  FBarHint.Color:=Application.HintColor;
  CreateTrayMenu;
  QueueSend(Address, Files); // sent by the timer / отправляется по таймеру

  // Start in the tray (not in debug mode)
  // Запуск сразу в трее (кроме режима отладки)
  if MinimizeToTray and (DebugMode = -1) then begin
    Application.ShowMainForm:=False;
    ShowWindow(Application.Handle, SW_HIDE);
    FHidden:=True;
    UpdateTray(TrayAdd);
  end;
end;

// Stop all threads and free resources
// Останавливает потоки и освобождает ресурсы
procedure TMain.FormClose(Sender: TObject; var Action: TCloseAction);
var
  i: Integer;
begin
  FTimer.Enabled:=False;
  // The threads never wait for the GUI, so it is safe to wait for them here
  // Потоки никогда не ждут интерфейс, поэтому здесь их безопасно дожидаться
  if FSend <> nil then
    FSend.Cancel;
  if FReceive <> nil then
    FReceive.Cancel;
  if FSend <> nil then
    FSend.WaitFor;
  if FReceive <> nil then
    FReceive.WaitFor;
  FreeAndNil(FSend);
  FreeAndNil(FReceive);
  for i:=0 to FRejects.Count - 1 do begin
    TReceiveThread(FRejects[i]).Cancel;
    TReceiveThread(FRejects[i]).WaitFor;
    TReceiveThread(FRejects[i]).Free;
  end;
  FreeAndNil(FRejects);
  ClearQueue;
  FreeAndNil(FQueue);
  FreeAndNil(FListener);
  FreeAndNil(AllowIPs);
  if FHidden then
    UpdateTray(TrayDelete);
end;

// Start or restart the server on ListenPort
// Запускает или перезапускает сервер на порту ListenPort
procedure TMain.StartListener;
begin
  FreeAndNil(FListener);
  if not ServerEnabled then
    Exit;
  try
    FListener:=TListenerThread.Create(ListenPort);
    SetStatus('');
  except
    on Exception do
      SetStatus(Format(IDS_PORT_UNAVAILABLE, [ListenPort]));
  end;
end;

procedure TMain.SetStatus(const S: string);
begin
  if S = '' then
    StatusBar.SimpleText:=''
  else
    StatusBar.SimpleText:=' ' + S;
  // The tooltip of the tray icon shows the same as the status bar
  // Подсказка значка в трее показывает то же, что и строка состояния
  if FHidden and (FTrayTip <> TrayHint) then
    UpdateTray(TrayUpdate);
end;

// Text of the tray tooltip
// Текст подсказки в трее
function TMain.TrayHint: string;
begin
  Result:=Trim(StatusBar.SimpleText);
  if Result = '' then
    Result:=Caption;
end;

// Add, change or remove the tray icon
// Добавляет, изменяет или удаляет значок в трее
procedure TMain.UpdateTray(Action: TTrayAction; const BalloonText: string);
begin
  FTrayTip:=TrayHint;
  Tray(Action, Handle, Application.Icon.Handle, FTrayTip, Caption, BalloonText);
end;

// Context menu of the tray icon
// Контекстное меню значка в трее
procedure TMain.CreateTrayMenu;
var
  Item: TMenuItem;
begin
  FTrayMenu:=TPopupMenu.Create(Self);
  Item:=TMenuItem.Create(FTrayMenu);
  Item.Caption:=IDS_ABOUT_TITLE;
  Item.OnClick:=AboutBtnClick;
  FTrayMenu.Items.Add(Item);
  Item:=TMenuItem.Create(FTrayMenu);
  Item.Caption:='-';
  FTrayMenu.Items.Add(Item);
  Item:=TMenuItem.Create(FTrayMenu);
  Item.Caption:=ExitBtn.Caption;
  Item.OnClick:=ExitBtnClick;
  FTrayMenu.Items.Add(Item);
end;

// Hide the window and the taskbar button, show the tray icon
// Скрывает окно и кнопку на панели задач, показывает значок в трее
procedure TMain.AppHide;
begin
  if FHidden then
    Exit;
  FHidden:=True;
  UpdateTray(TrayAdd);
  Hide;
  ShowWindow(Application.Handle, SW_HIDE);
end;

// Bring the window back from the tray
// Возвращает окно из трея
procedure TMain.AppShow;
begin
  if FHidden then begin
    FHidden:=False;
    Application.ShowMainForm:=True;
    ShowWindow(Application.Handle, SW_SHOW);
    Show;
    UpdateTray(TrayDelete);
  end;
  SetForegroundWindow(Handle);
end;

// Mouse actions on the tray icon
// Действия мышью на значке в трее
procedure TMain.WMTrayIcon(var Msg: TMessage);
var
  P: TPoint;
begin
  case Msg.LParam of
    WM_LBUTTONUP, WM_LBUTTONDBLCLK:
      AppShow;
    WM_RBUTTONUP:
      begin
        GetCursorPos(P);
        SetForegroundWindow(Handle); // otherwise the menu would not close / иначе меню не закроется
        FTrayMenu.Popup(P.X, P.Y);
        PostMessage(Handle, WM_NULL, 0, 0);
      end;
  end;
end;

// Messages with numbers that are only known at run time
// Сообщения, номера которых известны только во время работы
procedure TMain.DefaultHandler(var Message);
begin
  if (TMessage(Message).Msg = MsgTaskbarCreated) and FHidden then
    UpdateTray(TrayAdd) // Explorer was restarted / Проводник перезапущен
  else if TMessage(Message).Msg = MsgShowWindow then
    AppShow;
  inherited;
end;

// Minimize button
// Кнопка сворачивания
procedure TMain.WMSysCommand(var Msg: TWMSysCommand);
begin
  if MinimizeToTray and (Msg.CmdType and $FFF0 = SC_MINIMIZE) then
    AppHide
  else
    inherited;
end;

// The close button only hides the window if the tray option is on
// Крестик только сворачивает в трей, если эта настройка включена
procedure TMain.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose:=FAllowClose or not MinimizeToTray;
  if not CanClose then
    AppHide;
end;

// Windows is shutting down: do not block it
// Windows завершает работу: не мешаем
procedure TMain.WMQueryEndSession(var Msg: TWMQueryEndSession);
begin
  FAllowClose:=True;
  inherited;
end;

procedure TMain.WMEndSession(var Msg: TWMEndSession);
begin
  if not Msg.EndSession then
    FAllowClose:=False; // shutdown was cancelled / завершение отменено
  inherited;
end;

// Drag & drop files
procedure TMain.WMDropFiles(var Msg: TMessage);
var
  Drop: HDROP;
  i, Count, Len: Integer;
  Paths: TWideStringArray;
begin
  Drop:=HDROP(Msg.WParam);
  Count:=DragQueryFileW(Drop, $FFFFFFFF, nil, 0);
  SetLength(Paths, Count);
  for i:=0 to Count - 1 do begin
    Len:=DragQueryFileW(Drop, i, nil, 0);
    SetLength(Paths[i], Len);
    DragQueryFileW(Drop, i, PWideChar(Paths[i]), Len + 1);
  end;
  DragFinish(Drop);
  if Count > 0 then
    StartSending(Paths);
end;

// Start a transfer to the selected computer. While a transfer is running,
// the files are added to it or put in the queue
// Начинает передачу на выбранный компьютер. Если передача уже идёт,
// файлы добавляются к ней или ставятся в очередь
procedure TMain.StartSending(const Paths: TWideStringArray);
begin
  if Trim(CurAddress) = '' then
    ConnectionsForm.ShowModal;
  if Trim(CurAddress) = '' then
    Exit;
  if (FSend <> nil) or (FReceive <> nil) then begin
    QueueSend(Trim(CurAddress), Paths);
    ProcessQueue; // at once into the running transfer / сразу в идущую передачу
  end else
    BeginSend(Trim(CurAddress), Paths);
end;

procedure TMain.BeginSend(const Address: string; const Paths: TWideStringArray);
begin
  ResetSpeed;
  ProgressBar.Position:=0;
  ProgressBar.Visible:=True;
  AbortBtn.Enabled:=True;
  FSend:=TSendThread.Create(Address, ListenPort, Paths, UseChecksum);
  FSend.Resume;
end;

// Remember files passed with -f. Requests for the same computer are combined
// Запоминает файлы, переданные с -f. Запросы на один компьютер объединяются
procedure TMain.QueueSend(const Address: string; const Paths: TWideStringArray);
var
  Request: TSendRequest;
  i: Integer;
begin
  if Length(Paths) = 0 then
    Exit;
  Request:=nil;
  if FQueue.Count > 0 then
    Request:=TSendRequest(FQueue[FQueue.Count - 1]);
  if (Request = nil) or (Request.Address <> Address) then begin
    Request:=TSendRequest.Create;
    Request.Address:=Address;
    FQueue.Add(Request);
  end;
  for i:=0 to High(Paths) do
    AddString(Request.Paths, Paths[i]);
end;

// Start the next waiting transfer as soon as nothing else is running
// Запускает следующую ожидающую передачу, когда ничего другого не выполняется
procedure TMain.ProcessQueue;
var
  Request: TSendRequest;
  Address: string;
begin
  if (FQueue.Count = 0) or FQueueBusy then
    Exit;

  // Same computer as the running transfer: add to it, no new confirmation needed
  // Тот же компьютер, что и в идущей передаче: добавляем к ней без нового подтверждения
  if FSend <> nil then begin
    while FQueue.Count > 0 do begin
      Request:=TSendRequest(FQueue[0]);
      Address:=Request.Address;
      if Address = '' then
        Address:=Trim(CurAddress);
      if not SameText(Address, FSend.Host) or not FSend.AddPaths(Request.Paths) then
        Break;
      FQueue.Delete(0);
      Request.Free;
    end;
    Exit;
  end;

  if FAsking or (FReceive <> nil) or ConnectionsForm.Visible or SettingsForm.Visible then
    Exit;
  // A short pause, so that the receiver has finished the previous transfer
  // Короткая пауза, чтобы получатель успел завершить предыдущую передачу
  if GetTickCount - FQueueTick < 500 then
    Exit;

  Request:=TSendRequest(FQueue[0]);
  Address:=Request.Address;
  if Address = '' then
    Address:=Trim(CurAddress);
  if Address = '' then begin
    FQueueBusy:=True;
    try
      AppShow;
      ConnectionsForm.ShowModal;
    finally
      FQueueBusy:=False;
    end;
    Address:=Trim(CurAddress);
    if (FSend <> nil) or (FReceive <> nil) then
      Exit; // try again later / повторим позже
  end;

  FQueue.Delete(0);
  if Address <> '' then
    BeginSend(Address, Request.Paths);
  Request.Free;
end;

procedure TMain.ClearQueue;
var
  i: Integer;
begin
  for i:=0 to FQueue.Count - 1 do
    TSendRequest(FQueue[i]).Free;
  FQueue.Clear;
end;

// Files from a second instance. Only stored here: the sender is waiting
// Файлы от второй копии. Здесь только сохраняются: отправитель ждёт ответа
procedure TMain.WMCopyData(var Msg: TMessage);
var
  Data: PCopyDataStruct;
  S, Part: WideString;
  Address: string;
  Paths: TWideStringArray;
  i, Start: Integer;
  First: Boolean;
begin
  Data:=PCopyDataStruct(Msg.LParam);
  if Data^.dwData <> CopyDataFiles then begin
    inherited;
    Exit;
  end;
  SetString(S, PWideChar(Data^.lpData), Data^.cbData div SizeOf(WideChar));
  Start:=1;
  First:=True;
  for i:=1 to Length(S) do
    if S[i] = #0 then begin
      Part:=Copy(S, Start, i - Start);
      Start:=i + 1;
      if First then
        Address:=Part
      else
        AddString(Paths, Part);
      First:=False;
    end;
  if Address <> '' then
    CurAddress:=Address;
  QueueSend(Address, Paths);
  Msg.Result:=1;
end;

// Take over new connections from the listener
// Забирает новые соединения у слушающего потока
procedure TMain.AcceptConnections;
var
  Socket: TSocket;
  IP: string;
  Thread: TReceiveThread;
  i: Integer;
  Ask: Boolean;
begin
  if FListener = nil then
    Exit;
  while FListener.TakeConnection(Socket, IP) do begin
    Ask:=True;
    for i:=0 to AllowIPs.Count - 1 do
      if Trim(AllowIPs[i]) = IP then // exact match only / только точное совпадение
        Ask:=False;

    Thread:=TReceiveThread.Create(Socket, IP, SavePath, Ask, FReceive <> nil);
    if FReceive = nil then begin
      FReceive:=Thread;
      if FSend = nil then begin
        ResetSpeed;
        ProgressBar.Position:=0;
      end;
    end else
      FRejects.Add(Thread);
    Thread.Resume;
  end;
end;

// Ask the user whether to accept the files
// Спрашивает пользователя, принимать ли файлы
procedure TMain.AskPermission;
var
  Answer: Integer;
  S: string;
begin
  FAsking:=True; // the timer keeps running while the message box is open / таймер работает, пока открыт диалог
  try
    S:=Format(IDS_ALLOW_CONNECTION, [FReceive.HostName, FReceive.IP]);
    Answer:=MessageBox(Handle, PChar(S), PChar(Caption),
      MB_YESNO or MB_ICONQUESTION or MB_TOPMOST or MB_SETFOREGROUND);
    if FReceive <> nil then
      FReceive.Answer(Answer = IDYES);
  finally
    FAsking:=False;
  end;
end;

// Reset the speed measurement
// Сбрасывает замер скорости
procedure TMain.ResetSpeed;
begin
  FSpeedTick:=GetTickCount;
  FSpeedBytes:=0;
  FSpeed:=0;
end;

// Progress bar and status text of a running transfer
// Полоса прогресса и текст текущей передачи
procedure TMain.ShowProgress(const Status: TTransferStatus; Sending: Boolean);
var
  Percent, FilePercent: Integer;
  Elapsed: Cardinal;
  i, Waiting: Integer;
  S: string;
begin
  case Status.Phase of
    tpScanning: SetStatus(IDS_SCANNING);
    tpConnecting: SetStatus(IDS_CONNECT + '...');
    tpWaitingAccept, tpAsking: SetStatus(IDS_WAITING);
    tpTransferring, tpFinishing:
      begin
        Percent:=0;
        if Status.BytesTotal > 0 then
          Percent:=(Status.BytesDone * 100) div Status.BytesTotal
        else if Status.FilesTotal > 0 then
          Percent:=(Status.FilesDone * 100) div Status.FilesTotal;
        if Percent > 100 then
          Percent:=100;
        ProgressBar.Visible:=True;
        ProgressBar.Position:=Percent;

        Elapsed:=GetTickCount - FSpeedTick;
        if Elapsed >= 1000 then begin
          FSpeed:=(Status.BytesDone - FSpeedBytes) * 1000.0 / Elapsed;
          FSpeedBytes:=Status.BytesDone;
          FSpeedTick:=GetTickCount;
        end;

        if Sending then
          S:=Format(IDS_SENDING_FILES, [Status.FilesDone, Status.FilesTotal, Percent])
        else begin
          FilePercent:=100;
          if Status.FileSize > 0 then
            FilePercent:=(Status.FileDone * 100) div Status.FileSize;
          S:=Format(IDS_RECEIVING_FILES, [Status.FilesDone, Status.FilesTotal, FilePercent]);
        end;
        if FSpeed > 0 then
          S:=S + Format('  %.1f %s', [FSpeed / (1024 * 1024), IDS_MB_PER_SEC]);
        // Files that wait for a transfer of their own
        // Файлы, ожидающие отдельной передачи
        Waiting:=0;
        for i:=0 to FQueue.Count - 1 do
          Inc(Waiting, Length(TSendRequest(FQueue[i]).Paths));
        if Waiting > 0 then
          S:=S + '  +' + IntToStr(Waiting);
        SetStatus(S);
      end;
  end;
end;

// Tooltip with the progress (0-100%) while the mouse is over the progress bar.
// A window of its own, so that the value is updated while it is shown
// Подсказка с прогрессом (0-100%), пока мышь над полосой прогресса.
// Собственное окно, чтобы значение обновлялось, пока подсказка видна
procedure TMain.UpdateBarHint;
var
  P: TPoint;
  R: TRect;
  S: string;
begin
  GetCursorPos(P);
  if ProgressBar.Visible and IsWindowVisible(ProgressBar.Handle) and
     (WindowFromPoint(P) = ProgressBar.Handle) then
  begin
    S:=IntToStr(ProgressBar.Position) + '%';
    if S <> FBarHintText then begin
      FBarHintText:=S;
      R:=FBarHint.CalcHintRect(200, S, nil);
      OffsetRect(R, P.X, P.Y - R.Bottom - 4); // above the mouse pointer / над указателем мыши
      FBarHint.ActivateHint(R, S);
    end;
  end else if FBarHintText <> '' then begin
    FBarHintText:='';
    FBarHint.ReleaseHandle;
  end;
end;

// Final message of a transfer
// Итоговое сообщение передачи
procedure TMain.ShowResult(const Status: TTransferStatus; Sending: Boolean);
begin
  case Status.Outcome of
    toSuccess:
      if Sending then
        SetStatus(IDS_SUCCESS_SENT_FILES)
      else
        SetStatus(IDS_SUCCESS_RECEIVED_FILES);
    toWithErrors: SetStatus(Format(IDS_INCOMPLETE, [Status.FilesFailed]));
    toRejected: SetStatus(IDS_NOT_ALLOW_RECEIVE_FILES);
    toBusy: SetStatus(IDS_BUSY);
    toConnectFailed: SetStatus(IDS_FAIL_CONNECT);
    toConnectionLost: SetStatus(IDS_CONNECTION_LOST);
    toCancelled:
      if Sending then
        SetStatus(IDS_SENDING_FILES_ABORTED)
      else
        SetStatus(IDS_RECEIVING_FILES_ABORTED);
    toDiskError: SetStatus(IDS_DISK_ERROR);
  else
    SetStatus(IDS_TRANSFER_ERROR + ': ' + Status.ErrorText);
  end;

  // Balloon hint after receiving files while in the tray
  // Всплывающее сообщение после приёма файлов, когда программа в трее
  if FHidden and not Sending and (Status.Outcome in [toSuccess, toWithErrors]) then
    UpdateTray(TrayUpdate, Trim(StatusBar.SimpleText));
end;

// Polls the threads every 100 ms
// Опрашивает потоки каждые 100 мс
procedure TMain.TimerTick(Sender: TObject);
var
  i: Integer;
  Status: TTransferStatus;
begin
  AcceptConnections;

  for i:=FRejects.Count - 1 downto 0 do
    if TReceiveThread(FRejects[i]).Done then begin
      TReceiveThread(FRejects[i]).Free;
      FRejects.Delete(i);
    end;

  if FReceive <> nil then begin
    if FReceive.Done then begin
      if not FAsking then begin // the dialog still refers to the thread / диалог ещё использует этот поток
        ShowResult(FReceive.GetStatus, False);
        FreeAndNil(FReceive);
        FQueueTick:=GetTickCount;
      end;
    end else begin
      Status:=FReceive.GetStatus;
      if FSend = nil then begin
        AbortBtn.Enabled:=True;
        ShowProgress(Status, False);
      end;
      if (Status.Phase = tpAsking) and not FAsking then begin
        AskPermission;
        Exit;
      end;
    end;
  end;

  if FSend <> nil then begin
    if FSend.Done then begin
      ShowResult(FSend.GetStatus, True);
      FreeAndNil(FSend);
      FQueueTick:=GetTickCount;
    end else
      ShowProgress(FSend.GetStatus, True);
  end;

  if (FSend = nil) and (FReceive = nil) and AbortBtn.Enabled then begin
    AbortBtn.Enabled:=False;
    ProgressBar.Visible:=False;
    ProgressBar.Position:=0;
  end;

  ProcessQueue;
  UpdateBarHint; // after the progress was updated / после обновления прогресса
end;

// Cancel the running transfers / Прервать передачу
procedure TMain.AbortBtnClick(Sender: TObject);
begin
  ClearQueue;
  if FSend <> nil then
    FSend.Cancel;
  if FReceive <> nil then
    FReceive.Cancel;
end;

procedure TMain.AboutBtnClick(Sender: TObject);
begin
  if FAboutOpen then // chosen again in the tray menu / повторный выбор в меню трея
    Exit;
  FAboutOpen:=True;
  try
    Application.MessageBox(PChar(Caption + ' 2.0' + #13#10 +
    IDS_LAST_UPDATE + ' 27.12.26' + #13#10 +
    'https://r57zone.github.io' + #13#10 +
    'r57zone@gmail.com'), PChar(IDS_ABOUT_TITLE), MB_ICONINFORMATION or MB_SETFOREGROUND);
  finally
    FAboutOpen:=False;
  end;
end;

procedure TMain.ExitBtnClick(Sender: TObject);
begin
  FAllowClose:=True;
  Close;
end;

// Choose the target computer / Выбор компьютера
procedure TMain.ConSelBtnClick(Sender: TObject);
begin
  ConnectionsForm.ShowModal;
end;

procedure TMain.SettingsBtnClick(Sender: TObject);
begin
  SettingsForm.ShowModal;
end;

initialization
  MsgTaskbarCreated:=RegisterWindowMessage('TaskbarCreated');
  MsgShowWindow:=RegisterWindowMessage('ShareFiles_ShowWindow');

end.
