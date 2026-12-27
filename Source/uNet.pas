unit uNet;

// Thin buffered TCP layer on top of WinSock, meant to be used from worker threads.
// The socket is non-blocking; every wait is done with select() in short slices so
// that cancellation and timeouts are honoured quickly.
// Тонкий буферизованный TCP-слой поверх WinSock для использования из рабочих потоков.
// Сокет неблокирующий; любое ожидание выполняется через select() короткими отрезками,
// чтобы отмена и таймауты отрабатывали быстро.

interface

uses
  Windows, SysUtils, WinSock;

const
  NetBufferSize = 64 * 1024;

type
  ENetError = class(Exception);
  ENetCancelled = class(Exception);
  PCancelFlag = ^Boolean;

  TNetSocket = class
  private
    FSocket: TSocket;
    FCancel: PCancelFlag;
    FOut: array[0..NetBufferSize - 1] of Byte;
    FOutLen: Integer;
    FIn: array[0..NetBufferSize - 1] of Byte;
    FInPos, FInLen: Integer;
    function Wait(ForWrite: Boolean; TimeoutMs: Cardinal): Boolean;
    procedure SendRaw(Data: PAnsiChar; Len: Integer);
    function RecvRaw(Data: PAnsiChar; MaxLen: Integer; TimeoutMs: Cardinal): Integer;
    procedure SetOptions;
  public
    IdleTimeout: Cardinal;
    constructor Create(ACancel: PCancelFlag);
    constructor CreateAccepted(ASocket: TSocket; ACancel: PCancelFlag);
    destructor Destroy; override;
    procedure Connect(const Host: string; Port: Word; TimeoutMs: Cardinal);
    procedure Write(const Data; Len: Integer);
    procedure Flush;
    procedure Read(var Data; Len: Integer; TimeoutMs: Cardinal);
    function HasInput: Boolean;
    function PeerClosed: Boolean;
    procedure CloseGracefully;
  end;

function CreateListenSocket(Port: Word): TSocket;
function AcceptClient(Listener: TSocket; WaitMs: Cardinal; var RemoteIP: string): TSocket;
function HostNameOfIP(const IP: string): string;

implementation

const
  CancelGraceMs = 2000;
  SliceMs = 50;

// Raise ENetError with the last WinSock error code
// Вызывает ENetError с кодом последней ошибки WinSock
procedure RaiseNet(const Action: string);
begin
  raise ENetError.CreateFmt('%s failed (socket error %d)', [Action, WSAGetLastError]);
end;

// Declared here on purpose: the parameter types of ioctlsocket (and of the
// FIONBIO constant) in WinSock.pas differ between compiler versions
// Объявлено здесь намеренно: типы параметров ioctlsocket (и константы FIONBIO)
// в WinSock.pas различаются в разных версиях компилятора
function SetSocketMode(S: TSocket; Cmd: LongWord; var Arg: LongWord): Integer;
  stdcall; external 'wsock32.dll' name 'ioctlsocket';

// Switch the socket to non-blocking mode
// Переводит сокет в неблокирующий режим
procedure SetNonBlocking(S: TSocket);
const
  CmdNonBlocking = $8004667E; // FIONBIO
var
  Arg: LongWord;
begin
  Arg:=1;
  if SetSocketMode(S, CmdNonBlocking, Arg) <> 0 then
    RaiseNet('ioctlsocket');
end;

// select() for a single socket; True if it is ready
// select() для одного сокета; True, если он готов
function SelectOne(S: TSocket; ForWrite: Boolean; WaitMs: Cardinal): Boolean;
var
  Ready, Failed: TFDSet;
  Time: TTimeVal;
  R: Integer;
begin
  Ready.fd_count:=1;
  Ready.fd_array[0]:=S;
  Failed:=Ready;
  Time.tv_sec:=WaitMs div 1000;
  Time.tv_usec:=(WaitMs mod 1000) * 1000;
  if ForWrite then
    R:=select(0, nil, @Ready, @Failed, @Time)
  else
    R:=select(0, @Ready, nil, nil, @Time);
  if R = SOCKET_ERROR then
    RaiseNet('select');
  if ForWrite and (R > 0) and (Failed.fd_count > 0) then
    raise ENetError.Create('Connection failed');
  Result:=R > 0;
end;

// Socket object for an outgoing connection
// Объект сокета для исходящего соединения
constructor TNetSocket.Create(ACancel: PCancelFlag);
begin
  inherited Create;
  FCancel:=ACancel;
  FSocket:=INVALID_SOCKET;
  IdleTimeout:=120000;
end;

// Wrap a socket returned by accept()
// Оборачивает сокет, полученный от accept()
constructor TNetSocket.CreateAccepted(ASocket: TSocket; ACancel: PCancelFlag);
begin
  Create(ACancel);
  FSocket:=ASocket;
  SetNonBlocking(FSocket);
  SetOptions;
end;

// Close the socket
// Закрывает сокет
destructor TNetSocket.Destroy;
begin
  if FSocket <> INVALID_SOCKET then
    closesocket(FSocket);
  inherited;
end;

// Buffer sizes and TCP_NODELAY
// Размеры буферов и TCP_NODELAY
procedure TNetSocket.SetOptions;
var
  Value: Integer;
begin
  Value:=256 * 1024;
  setsockopt(FSocket, SOL_SOCKET, SO_SNDBUF, PAnsiChar(@Value), SizeOf(Value));
  setsockopt(FSocket, SOL_SOCKET, SO_RCVBUF, PAnsiChar(@Value), SizeOf(Value));
  // We do our own buffering, so Nagle's algorithm would only add latency
  // Буферизацию делаем сами, поэтому алгоритм Нейгла только добавил бы задержку
  Value:=1;
  setsockopt(FSocket, IPPROTO_TCP, TCP_NODELAY, PAnsiChar(@Value), SizeOf(Value));
end;

// Resolve the host and connect (cancellable, with timeout)
// Определяет адрес и подключается (с отменой и таймаутом)
procedure TNetSocket.Connect(const Host: string; Port: Word; TimeoutMs: Cardinal);
var
  Addr: TSockAddrIn;
  Entry: PHostEnt;
  Start: Cardinal;
begin
  FillChar(Addr, SizeOf(Addr), 0);
  Addr.sin_family:=AF_INET;
  Addr.sin_port:=htons(Port);
  Addr.sin_addr.S_addr:=inet_addr(PAnsiChar(AnsiString(Host)));
  if LongWord(Addr.sin_addr.S_addr) = $FFFFFFFF then
  begin
    Entry:=gethostbyname(PAnsiChar(AnsiString(Host)));
    if Entry = nil then
      raise ENetError.Create('Unknown host: ' + Host);
    Move(Entry^.h_addr_list^^, Addr.sin_addr, SizeOf(Addr.sin_addr));
  end;

  FSocket:=socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if FSocket = INVALID_SOCKET then
    RaiseNet('socket');
  SetNonBlocking(FSocket);
  SetOptions;

  if WinSock.connect(FSocket, Addr, SizeOf(Addr)) <> 0 then
  begin
    if WSAGetLastError <> WSAEWOULDBLOCK then
      RaiseNet('connect');
    Start:=GetTickCount;
    while not SelectOne(FSocket, True, SliceMs) do
    begin
      if FCancel^ then
        raise ENetCancelled.Create('Cancelled');
      if GetTickCount - Start > TimeoutMs then
        raise ENetError.Create('Connection timed out');
    end;
  end;
end;

// Waits for the socket. Reading is interrupted by a cancel request immediately.
// Writing gets a short grace period so that the current frame can be completed
// and an abort message can still be sent on a clean frame boundary.
// Ожидание готовности сокета. Чтение прерывается отменой сразу.
// Записи даётся небольшая отсрочка, чтобы дописать текущий кадр
// и отправить сообщение об отмене строго на границе кадров.
function TNetSocket.Wait(ForWrite: Boolean; TimeoutMs: Cardinal): Boolean;
var
  Start, CancelStart: Cardinal;
  Cancelling: Boolean;
begin
  Start:=GetTickCount;
  CancelStart:=0;
  Cancelling:=False;
  repeat
    if FCancel^ then
    begin
      if not ForWrite then
        raise ENetCancelled.Create('Cancelled');
      if not Cancelling then
      begin
        Cancelling:=True;
        CancelStart:=GetTickCount;
      end
      else if GetTickCount - CancelStart > CancelGraceMs then
        raise ENetCancelled.Create('Cancelled');
    end;
    Result:=SelectOne(FSocket, ForWrite, SliceMs);
  until Result or (GetTickCount - Start > TimeoutMs);
end;

// Send the whole block, waiting when the socket is full
// Отправляет блок целиком, ожидая при заполненном сокете
procedure TNetSocket.SendRaw(Data: PAnsiChar; Len: Integer);
var
  N: Integer;
begin
  while Len > 0 do
  begin
    N:=send(FSocket, Data^, Len, 0);
    if N > 0 then
    begin
      Inc(Data, N);
      Dec(Len, N);
    end
    else
    begin
      if WSAGetLastError <> WSAEWOULDBLOCK then
        RaiseNet('send');
      if not Wait(True, IdleTimeout) then
        raise ENetError.Create('Send timed out');
    end;
  end;
end;

// Receive at least one byte
// Получает хотя бы один байт
function TNetSocket.RecvRaw(Data: PAnsiChar; MaxLen: Integer; TimeoutMs: Cardinal): Integer;
begin
  repeat
    if FCancel^ then
      raise ENetCancelled.Create('Cancelled');
    Result:=recv(FSocket, Data^, MaxLen, 0);
    if Result > 0 then
      Exit;
    if Result = 0 then
      raise ENetError.Create('Connection closed by the other side');
    if WSAGetLastError <> WSAEWOULDBLOCK then
      RaiseNet('recv');
    if not Wait(False, TimeoutMs) then
      raise ENetError.Create('Receive timed out');
  until False;
end;

// Buffered write: many small frames leave in one packet
// Буферизованная запись: мелкие кадры уходят одним пакетом
procedure TNetSocket.Write(const Data; Len: Integer);
var
  P: PAnsiChar;
  N: Integer;
begin
  P:=PAnsiChar(@Data);
  while Len > 0 do
  begin
    if (FOutLen = 0) and (Len >= NetBufferSize) then
    begin
      SendRaw(P, Len);
      Exit;
    end;
    N:=NetBufferSize - FOutLen;
    if N > Len then
      N:=Len;
    Move(P^, FOut[FOutLen], N);
    Inc(FOutLen, N);
    Inc(P, N);
    Dec(Len, N);
    if FOutLen = NetBufferSize then
      Flush;
  end;
end;

// Send the output buffer
// Отправляет исходящий буфер
procedure TNetSocket.Flush;
begin
  if FOutLen > 0 then
  begin
    SendRaw(PAnsiChar(@FOut[0]), FOutLen);
    FOutLen:=0;
  end;
end;

// Read exactly Len bytes
// Читает ровно Len байт
procedure TNetSocket.Read(var Data; Len: Integer; TimeoutMs: Cardinal);
var
  P: PAnsiChar;
  N: Integer;
begin
  P:=PAnsiChar(@Data);
  while Len > 0 do
  begin
    if FInPos = FInLen then
    begin
      FInLen:=0;
      FInPos:=0;
      FInLen:=RecvRaw(PAnsiChar(@FIn[0]), NetBufferSize, TimeoutMs);
    end;
    N:=FInLen - FInPos;
    if N > Len then
      N:=Len;
    Move(FIn[FInPos], P^, N);
    Inc(FInPos, N);
    Inc(P, N);
    Dec(Len, N);
  end;
end;

// Is there something to read right now?
// Есть ли сейчас данные для чтения?
function TNetSocket.HasInput: Boolean;
begin
  Result:=(FInPos < FInLen) or SelectOne(FSocket, False, 0);
end;

// Has the other side closed the connection?
// Закрыла ли другая сторона соединение?
function TNetSocket.PeerClosed: Boolean;
var
  B: Byte;
begin
  Result:=(FInPos = FInLen) and SelectOne(FSocket, False, 0) and
    (recv(FSocket, B, 1, MSG_PEEK) <= 0);
end;

// Closing a socket that still has unread data resets the connection and may
// destroy the last message we sent. So: stop sending, then drain until the
// other side closes (bounded in time).
// Закрытие сокета с непрочитанными данными сбрасывает соединение и может
// уничтожить последнее отправленное сообщение. Поэтому: прекращаем отправку и
// вычитываем данные, пока другая сторона не закроется (с ограничением по времени).
procedure TNetSocket.CloseGracefully;
var
  Start: Cardinal;
  N: Integer;
begin
  if FSocket = INVALID_SOCKET then
    Exit;
  try
    shutdown(FSocket, 1); // SD_SEND
    Start:=GetTickCount;
    while GetTickCount - Start < 3000 do
      if SelectOne(FSocket, False, SliceMs) then
      begin
        N:=recv(FSocket, FIn[0], NetBufferSize, 0);
        if (N = 0) or ((N < 0) and (WSAGetLastError <> WSAEWOULDBLOCK)) then
          Break;
      end;
  except
    on ENetError do ; // closing anyway / всё равно закрываем
  end;
  closesocket(FSocket);
  FSocket:=INVALID_SOCKET;
end;

// Create the listening socket of the server
// Создаёт слушающий сокет сервера
function CreateListenSocket(Port: Word): TSocket;
var
  Addr: TSockAddrIn;
begin
  Result:=socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Result = INVALID_SOCKET then
    RaiseNet('socket');
  FillChar(Addr, SizeOf(Addr), 0);
  Addr.sin_family:=AF_INET;
  Addr.sin_port:=htons(Port);
  Addr.sin_addr.S_addr:=INADDR_ANY;
  if (bind(Result, Addr, SizeOf(Addr)) <> 0) or (listen(Result, 8) <> 0) then
  begin
    closesocket(Result);
    Result:=INVALID_SOCKET;
    raise ENetError.CreateFmt('Port %d is not available', [Port]);
  end;
end;

// Wait up to WaitMs for an incoming connection
// Ждёт входящее соединение не дольше WaitMs
function AcceptClient(Listener: TSocket; WaitMs: Cardinal; var RemoteIP: string): TSocket;
var
  Addr: TSockAddrIn;
  Len: Integer;
begin
  Result:=INVALID_SOCKET;
  if not SelectOne(Listener, False, WaitMs) then
    Exit;
  Len:=SizeOf(Addr);
  Result:=accept(Listener, @Addr, @Len);
  if Result <> INVALID_SOCKET then
    RemoteIP:=string(AnsiString(inet_ntoa(Addr.sin_addr)));
end;

// Computer name for the confirmation dialog
// Имя компьютера для диалога подтверждения
function HostNameOfIP(const IP: string): string;
var
  Addr: Integer;
  Entry: PHostEnt;
begin
  Result:=IP;
  Addr:=inet_addr(PAnsiChar(AnsiString(IP)));
  Entry:=gethostbyaddr(PAnsiChar(@Addr), SizeOf(Addr), AF_INET);
  if Entry <> nil then
    Result:=string(AnsiString(Entry^.h_name));
end;

var
  WSAData: TWSAData;

initialization
  WSAStartup($0202, WSAData);

finalization
  WSACleanup;

end.
