unit uTray;

// Icon in the notification area with tooltip and balloon hint
// «начок в области уведомлений с подсказкой и всплывающим сообщением

interface

uses
  Windows, Messages, SysUtils, ShellAPI;

const
  WM_TRAYICON = WM_USER + 1;

type
  TTrayAction = (TrayAdd, TrayUpdate, TrayDelete);

procedure Tray(Action: TTrayAction; Wnd: HWND; Icon: HICON; const Tip: string;
  const BalloonTitle: string = ''; const BalloonText: string = '');

implementation

type
  // ShellAPI of Delphi 7 knows only the old structure without balloon hints
  // ¬ ShellAPI из Delphi 7 только стара€ структура без всплывающих сообщений
  TTrayData = record
    cbSize: DWORD;
    Wnd: HWND;
    uID: UINT;
    uFlags: UINT;
    uCallbackMessage: UINT;
    hIcon: HICON;
    szTip: array[0..127] of AnsiChar;
    dwState: DWORD;
    dwStateMask: DWORD;
    szInfo: array[0..255] of AnsiChar;
    uTimeout: UINT;
    szInfoTitle: array[0..63] of AnsiChar;
    dwInfoFlags: DWORD;
  end;

const
  FlagInfo = $10;    // NIF_INFO
  IconInfo = $01;    // NIIF_INFO

function NotifyIcon(Message: DWORD; var Data: TTrayData): BOOL; stdcall;
  external 'shell32.dll' name 'Shell_NotifyIconA';

procedure Tray(Action: TTrayAction; Wnd: HWND; Icon: HICON; const Tip: string;
  const BalloonTitle: string; const BalloonText: string);
var
  Data: TTrayData;
begin
  FillChar(Data, SizeOf(Data), 0);
  Data.cbSize:=SizeOf(Data);
  Data.Wnd:=Wnd;
  Data.uID:=1;
  Data.uFlags:=NIF_MESSAGE or NIF_ICON or NIF_TIP;
  Data.uCallbackMessage:=WM_TRAYICON;
  Data.hIcon:=Icon;
  StrPLCopy(Data.szTip, AnsiString(Tip), High(Data.szTip));
  if BalloonText <> '' then begin
    Data.uFlags:=Data.uFlags or FlagInfo;
    Data.dwInfoFlags:=IconInfo;
    StrPLCopy(Data.szInfoTitle, AnsiString(BalloonTitle), High(Data.szInfoTitle));
    StrPLCopy(Data.szInfo, AnsiString(BalloonText), High(Data.szInfo));
  end;
  case Action of
    TrayAdd: NotifyIcon(NIM_ADD, Data);
    TrayUpdate: NotifyIcon(NIM_MODIFY, Data);
    TrayDelete: NotifyIcon(NIM_DELETE, Data);
  end;
end;

end.
