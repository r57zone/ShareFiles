unit uTransfer;

// Worker threads. They never touch the GUI and never call Synchronize; the main
// form polls a snapshot of their state with a timer.
// Рабочие потоки. Они не обращаются к интерфейсу и не вызывают Synchronize;
// главная форма по таймеру опрашивает копию их состояния.

interface

uses
  Windows, SysUtils, Classes, WinSock, uNet, uProtocol, uFiles;

type
  // Current step of a transfer
  // Текущий этап передачи
  TTransferPhase = (tpStarting, tpScanning, tpConnecting, tpWaitingAccept, tpAsking,
    tpTransferring, tpFinishing);

  // How a transfer ended
  // Чем закончилась передача
  TTransferOutcome = (toRunning, toSuccess, toWithErrors, toRejected, toBusy,
    toConnectFailed, toConnectionLost, toCancelled, toDiskError, toError);

  // Snapshot of the progress for the GUI
  // Копия состояния для интерфейса
  TTransferStatus = record
    Phase: TTransferPhase;
    Outcome: TTransferOutcome;
    FilesTotal, FilesDone, FilesFailed: Integer;
    BytesTotal, BytesDone: Int64;
    FileSize, FileDone: Int64;
    ErrorText: string;
  end;

  TTransferThread = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FStatus: TTransferStatus;
    FCancelled: Boolean;
    FDone: Boolean;
    procedure SetPhase(Phase: TTransferPhase);
    procedure BeginFile(Size: Int64);
    procedure AddBytes(Count: Integer);
    procedure EndFile(Success: Boolean);
    procedure SetTotals(Files: Integer; Bytes: Int64);
    procedure CheckCancel;
  protected
    FSock: TNetSocket;
    FPayload: TPayload;
    function Run: TTransferOutcome; virtual; abstract;
    procedure Execute; override;
    // The peer sent ABORT: translate the reason
    // Другая сторона прислала ABORT: переводим причину в результат
    function AbortOutcome(Len: Integer): TTransferOutcome;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Cancel; virtual;
    function GetStatus: TTransferStatus;
    property Done: Boolean read FDone;
  end;

  // Sends files
  // Отправляет файлы
  TSendThread = class(TTransferThread)
  private
    FHost: string;
    FPort: Word;
    FPaths: TWideStringArray;
    FList: TSendList;
    FChecksum: Boolean;
    FAbortLen: Integer;
    FPeerAborted: Boolean;
    FPending: TWideStringArray; // added while running / добавлены во время передачи
    FClosed: Boolean;           // too late to add more / добавлять уже поздно
    FMoreTick: Cardinal;
    procedure SendTotals;
    procedure ScanStep;
    function AddPending(CloseIfNone: Boolean): Boolean;
    function SendFile(Item: TSendItem): Boolean;
    procedure CheckPeer;
    function Transfer: TTransferOutcome;
  protected
    function Run: TTransferOutcome; override;
  public
    constructor Create(const AHost: string; APort: Word; const APaths: TWideStringArray;
      AChecksum: Boolean);
    // Add files to the running transfer; False if it is already finishing
    // Добавляет файлы к идущей передаче; False, если она уже завершается
    function AddPaths(const APaths: TWideStringArray): Boolean;
    property Host: string read FHost;
  end;

  // Receives files
  // Принимает файлы
  TReceiveThread = class(TTransferThread)
  private
    FHandle: TSocket;
    FIP, FHostName: string;
    FDir: WideString;
    FAsk, FBusy: Boolean;
    FAnswer: THandle;
    FAccepted: Boolean;
    FFile: THandle;
    FTarget, FTemp: WideString;
    FRemaining, FTime: Int64;
    FCRC: LongWord;
    FInFile, FFileOk: Boolean;
    FChecksum: Boolean;
    FStored, FFailed: Integer;
    FDiskError: Boolean;
    FLastDir: WideString;
    procedure StartFile(Len: Integer);
    procedure WriteData(Len: Integer);
    procedure FinishFile(Len: Integer);
    procedure CountFile(Success: Boolean);
    procedure DiscardFile;
    procedure MakeDir(Len: Integer);
    function Transfer: TTransferOutcome;
  protected
    function Run: TTransferOutcome; override;
  public
    // ABusy: only tell the sender that we cannot take files right now
    // ABusy: только сообщить отправителю, что сейчас принять файлы нельзя
    constructor Create(ASocket: TSocket; const AIP: string; const ADir: WideString;
      AAsk, ABusy: Boolean);
    destructor Destroy; override;
    procedure Cancel; override;
    procedure Answer(Accept: Boolean);
    property IP: string read FIP;
    property HostName: string read FHostName;
    property Busy: Boolean read FBusy;
  end;

  // Waits for incoming connections
  // Ожидает входящие соединения
  TListenerThread = class(TThread)
  private
    FSocket: TSocket;
    FLock: TRTLCriticalSection;
    FQueue: TStringList; // Objects = socket handles, strings = IP addresses / Objects = дескрипторы сокетов, строки = IP-адреса
  protected
    procedure Execute; override;
  public
    constructor Create(Port: Word); // raises ENetError if the port is taken / вызывает ENetError, если порт занят
    destructor Destroy; override;
    function TakeConnection(var Socket: TSocket; var IP: string): Boolean;
  end;

implementation

const
  ConnectTimeout = 10000;
  HandshakeTimeout = 15000;
  AnswerTimeout = 10 * 60 * 1000;

{ TTransferThread }

// Common base of sender and receiver
// Общая основа отправителя и получателя
constructor TTransferThread.Create;
begin
  InitializeCriticalSection(FLock);
  inherited Create(True); // the caller calls Resume / Resume вызывает создатель потока
  FreeOnTerminate:=False;
end;

// Wait for the thread and release the lock
// Дожидается потока и удаляет критическую секцию
destructor TTransferThread.Destroy;
begin
  inherited;
  DeleteCriticalSection(FLock);
end;

// Ask the thread to stop
// Просит поток остановиться
procedure TTransferThread.Cancel;
begin
  FCancelled:=True;
end;

// Raise an exception if cancellation was requested
// Вызывает исключение, если запрошена отмена
procedure TTransferThread.CheckCancel;
begin
  if FCancelled then
    raise ENetCancelled.Create('Cancelled');
end;

// Thread-safe copy of the progress
// Потокобезопасная копия состояния
function TTransferThread.GetStatus: TTransferStatus;
begin
  EnterCriticalSection(FLock);
  Result:=FStatus;
  LeaveCriticalSection(FLock);
end;

// Set the current phase
// Устанавливает текущий этап
procedure TTransferThread.SetPhase(Phase: TTransferPhase);
begin
  EnterCriticalSection(FLock);
  FStatus.Phase:=Phase;
  LeaveCriticalSection(FLock);
end;

// Total number of files and bytes
// Общее число файлов и байт
procedure TTransferThread.SetTotals(Files: Integer; Bytes: Int64);
begin
  EnterCriticalSection(FLock);
  FStatus.FilesTotal:=Files;
  FStatus.BytesTotal:=Bytes;
  LeaveCriticalSection(FLock);
end;

// A new file starts
// Начат новый файл
procedure TTransferThread.BeginFile(Size: Int64);
begin
  EnterCriticalSection(FLock);
  FStatus.FileSize:=Size;
  FStatus.FileDone:=0;
  LeaveCriticalSection(FLock);
end;

// Count the transferred bytes
// Учитывает переданные байты
procedure TTransferThread.AddBytes(Count: Integer);
begin
  EnterCriticalSection(FLock);
  Inc(FStatus.FileDone, Count);
  Inc(FStatus.BytesDone, Count);
  LeaveCriticalSection(FLock);
end;

// Count a finished or failed file
// Учитывает переданный или неудавшийся файл
procedure TTransferThread.EndFile(Success: Boolean);
begin
  EnterCriticalSection(FLock);
  if Success then
    Inc(FStatus.FilesDone)
  else
    Inc(FStatus.FilesFailed);
  LeaveCriticalSection(FLock);
end;

// Reason of a received ABORT frame
// Причина полученного кадра ABORT
function TTransferThread.AbortOutcome(Len: Integer): TTransferOutcome;
begin
  if (Len >= 1) and (FPayload[0] = abortByUser) then
    Result:=toCancelled
  else if (Len >= 1) and (FPayload[0] = abortDiskError) then
    Result:=toDiskError
  else
    Result:=toError;
end;

// Run the transfer and turn exceptions into a result
// Выполняет передачу и превращает исключения в результат
procedure TTransferThread.Execute;
var
  Outcome: TTransferOutcome;
  Text: string;
begin
  Outcome:=toError;
  Text:='';
  try
    try
      Outcome:=Run;
    except
      on ENetCancelled do
        Outcome:=toCancelled;
      on E: ENetError do
      begin
        if FStatus.Phase = tpConnecting then
          Outcome:=toConnectFailed
        else
          Outcome:=toConnectionLost;
        Text:=E.Message;
      end;
      on E: Exception do
        Text:=E.Message;
    end;
  finally
    FreeAndNil(FSock);
    EnterCriticalSection(FLock);
    FStatus.Outcome:=Outcome;
    FStatus.ErrorText:=Text;
    LeaveCriticalSection(FLock);
    FDone:=True;
  end;
end;

{ TSendThread }

// Sends the given files and folders to Host
// Отправляет указанные файлы и папки на Host
constructor TSendThread.Create(const AHost: string; APort: Word;
  const APaths: TWideStringArray; AChecksum: Boolean);
begin
  inherited Create;
  FHost:=AHost;
  FPort:=APort;
  FPaths:=APaths;
  FChecksum:=AChecksum;
end;

// Called by the GUI thread
// Вызывается потоком интерфейса
function TSendThread.AddPaths(const APaths: TWideStringArray): Boolean;
var
  i, Count: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Result:=not FClosed and not FDone and not FCancelled;
    if Result then begin
      Count:=Length(FPending);
      SetLength(FPending, Count + Length(APaths));
      for i:=0 to High(APaths) do
        FPending[Count + i]:=APaths[i];
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

// Tell the receiver (and the GUI) the new totals
// Сообщает получателю (и интерфейсу) новые итоги
procedure TSendThread.SendTotals;
var
  More: TMoreMsg;
begin
  More.Files:=FList.Files;
  More.Dirs:=FList.Dirs;
  More.Bytes:=FList.TotalBytes;
  SetTotals(FList.Files, FList.TotalBytes);
  SendFrame(FSock, fkMore, More, SizeOf(More));
  FSock.Flush;
  FMoreTick:=GetTickCount;
end;

// A long scan must not look like a dead connection to the receiver
// Долгий обход папок не должен выглядеть для получателя как обрыв связи
procedure TSendThread.ScanStep;
begin
  if GetTickCount - FMoreTick >= 1000 then begin
    CheckPeer;
    SendTotals;
  end;
end;

// Scan the files added in the meantime; False if there are none.
// CloseIfNone: from now on nothing more is accepted
// Обходит добавленные тем временем файлы; False, если их нет.
// CloseIfNone: после этого больше ничего не принимается
function TSendThread.AddPending(CloseIfNone: Boolean): Boolean;
var
  Paths: TWideStringArray;
  i: Integer;
begin
  EnterCriticalSection(FLock);
  Paths:=FPending;
  FPending:=nil;
  Result:=Length(Paths) > 0;
  if CloseIfNone and not Result then
    FClosed:=True;
  LeaveCriticalSection(FLock);
  if not Result then
    Exit;

  FMoreTick:=GetTickCount;
  FList.OnStep:=ScanStep;
  try
    for i:=0 to High(Paths) do
    begin
      CheckCancel;
      FList.AddPath(Paths[i]);
    end;
  finally
    FList.OnStep:=nil;
  end;
  CheckCancel;
  SendTotals;
end;

// The receiver only talks during a transfer if it wants to stop it
// Во время передачи получатель пишет только тогда, когда хочет её остановить
procedure TSendThread.CheckPeer;
begin
  if not FSock.HasInput then
    Exit;
  if ReadFrame(FSock, FPayload, FAbortLen, HandshakeTimeout) <> fkAbort then
    raise EProtocolError.Create('Unexpected message from the receiver');
  FPeerAborted:=True;
  Abort; // silent EAbort, handled in Run / тихое исключение EAbort, обрабатывается в Run
end;

// Send one file; False if it cannot be read
// Отправляет один файл; False, если его не прочитать
function TSendThread.SendFile(Item: TSendItem): Boolean;
var
  FileHandle: THandle;
  Info: TFileMsg;
  Buffer: TPayload;
  Left: Int64;
  Want, Got: DWORD;
  CRC: LongWord;
begin
  Result:=False;
  FileHandle:=OpenForRead(Item.FullName);
  if (FileHandle = INVALID_HANDLE_VALUE) or
     not HandleSizeAndTime(FileHandle, Info.Size, Info.Time) then
  begin
    if FileHandle <> INVALID_HANDLE_VALUE then
      CloseHandle(FileHandle);
    SendSignal(FSock, fkFileCancel);
    Exit;
  end;
  try
    SendName(FSock, fkFile, Info, SizeOf(Info), Item.RelName);
    BeginFile(Info.Size);
    Left:=Info.Size;
    CRC:=0;
    while Left > 0 do
    begin
      CheckCancel;
      CheckPeer;
      AddPending(False); // show added files at once, even during a large file / сразу учитываем добавленное, даже во время большого файла
      Want:=DataChunkSize;
      if Left < Want then
        Want:=Left;
      if not ReadFile(FileHandle, Buffer[0], Want, Got, nil) or (Got = 0) then
      begin
        SendSignal(FSock, fkFileCancel); // read error or file got shorter / ошибка чтения или файл стал короче
        Exit;
      end;
      if FChecksum then
        CRC:=UpdateCRC32(CRC, Buffer[0], Got);
      SendFrame(FSock, fkData, Buffer[0], Got);
      Dec(Left, Got);
      AddBytes(Got);
    end;
    SendFrame(FSock, fkFileEnd, CRC, SizeOf(CRC));
    Result:=True;
  finally
    CloseHandle(FileHandle);
  end;
end;

// Connect, ask for permission, send everything, wait for the result
// Подключение, запрос разрешения, отправка всего и ожидание итога
function TSendThread.Transfer: TTransferOutcome;
var
  Hello: THelloMsg;
  Start: TBeginMsg;
  Reply: TResultMsg;
  Item: TSendItem;
  i, Len: Integer;
  Kind: Byte;
begin
  SetPhase(tpConnecting);
  FSock:=TNetSocket.Create(@FCancelled);
  FSock.Connect(FHost, FPort, ConnectTimeout);

  Hello.Magic:=ProtocolMagic;
  Hello.Version:=ProtocolVersion;
  SendFrame(FSock, fkHello, Hello, SizeOf(Hello));
  FSock.Flush;

  SetPhase(tpWaitingAccept);
  Kind:=ReadFrame(FSock, FPayload, Len, AnswerTimeout);
  if Kind = fkReject then
  begin
    if (Len >= 1) and (FPayload[0] = reasonBusy) then
      Result:=toBusy
    else if (Len >= 1) and (FPayload[0] = reasonDeclined) then
      Result:=toRejected
    else
      Result:=toError;
    Exit;
  end;
  if Kind <> fkAccept then
    raise EProtocolError.Create('Unexpected answer from the receiver');

  SetPhase(tpTransferring);
  Start.Files:=FList.Files;
  Start.Dirs:=FList.Dirs;
  Start.Bytes:=FList.TotalBytes;
  Start.Flags:=0;
  if FChecksum then // the receiver follows this flag / получатель следует этому флагу
    Start.Flags:=flagChecksum;
  SendFrame(FSock, fkBegin, Start, SizeOf(Start));

  i:=0;
  repeat
    while i < FList.Count do // the list may grow meanwhile / список может пополняться
    begin
      CheckCancel;
      CheckPeer;
      Item:=FList[i];
      if Item.IsDir then
        SendName(FSock, fkDir, Item, 0, Item.RelName)
      else
        EndFile(SendFile(Item));
      Inc(i);
      AddPending(False);
    end;
  until not AddPending(True);

  SetPhase(tpFinishing);
  SendSignal(FSock, fkDone);
  FSock.Flush;

  Kind:=ReadFrame(FSock, FPayload, Len, FSock.IdleTimeout);
  if Kind = fkAbort then
  begin
    Result:=AbortOutcome(Len);
    Exit;
  end;
  if (Kind <> fkResult) or (Len <> SizeOf(Reply)) then
    raise EProtocolError.Create('Unexpected answer from the receiver');
  Move(FPayload[0], Reply, SizeOf(Reply));

  EnterCriticalSection(FLock);
  FStatus.FilesDone:=Reply.Stored;       // what really arrived / сколько действительно получено
  FStatus.FilesFailed:=Integer(Reply.Failed) + FList.Errors;
  LeaveCriticalSection(FLock);

  if (Reply.Failed = 0) and (FList.Errors = 0) then
    Result:=toSuccess
  else
    Result:=toWithErrors;
end;

// Scan the files, then transfer them
// Сначала сканирует файлы, затем передаёт их
function TSendThread.Run: TTransferOutcome;
var
  i: Integer;
begin
  Result:=toError;
  FList:=TSendList.Create(@FCancelled);
  try
    SetPhase(tpScanning);
    for i:=0 to High(FPaths) do
    begin
      CheckCancel;
      FList.AddPath(FPaths[i]);
    end;
    CheckCancel;
    SetTotals(FList.Files, FList.TotalBytes);
    if FList.Count = 0 then
      raise Exception.Create('Nothing to send: the files cannot be read');

    try
      Result:=Transfer;
    except
      on EAbort do
        Result:=AbortOutcome(FAbortLen);
      on ENetCancelled do
      begin
        // Tell the receiver why we stop (best effort, frame boundary)
        // Сообщаем получателю причину остановки (по возможности, на границе кадра)
        if FStatus.Phase in [tpTransferring, tpFinishing] then
        try
          SendReason(FSock, fkAbort, abortByUser);
          FSock.CloseGracefully;
        except
          on Exception do ;
        end;
        raise;
      end;
      on E: ENetError do
      begin
        // The connection may have broken because the receiver gave up:
        // its ABORT message can still be waiting in the input buffer
        // Соединение могло оборваться из-за отказа получателя:
        // его сообщение ABORT может ещё лежать во входном буфере
        try
          if (FStatus.Phase in [tpTransferring, tpFinishing]) and not FPeerAborted then
            CheckPeer;
        except
          on EAbort do
          begin
            Result:=AbortOutcome(FAbortLen);
            Exit;
          end;
          on Exception do ;
        end;
        raise ENetError.Create(E.Message);
      end;
    end;
  finally
    FreeAndNil(FList);
  end;
end;

{ TReceiveThread }

// Handles one incoming connection
// Обслуживает одно входящее соединение
constructor TReceiveThread.Create(ASocket: TSocket; const AIP: string;
  const ADir: WideString; AAsk, ABusy: Boolean);
begin
  inherited Create;
  FHandle:=ASocket;
  FIP:=AIP;
  FDir:=ADir;
  while (FDir <> '') and (FDir[Length(FDir)] = '\') do
    SetLength(FDir, Length(FDir) - 1);
  FAsk:=AAsk;
  FBusy:=ABusy;
  FFile:=INVALID_HANDLE_VALUE;
  FAnswer:=CreateEvent(nil, True, False, nil);
end;

// Release the answer event
// Освобождает событие ответа
destructor TReceiveThread.Destroy;
begin
  inherited;
  CloseHandle(FAnswer);
end;

// Stop, also while waiting for the answer of the user
// Останавливает, в том числе во время ожидания ответа пользователя
procedure TReceiveThread.Cancel;
begin
  inherited;
  SetEvent(FAnswer);
end;

// Answer of the user to the confirmation dialog
// Ответ пользователя в диалоге подтверждения
procedure TReceiveThread.Answer(Accept: Boolean);
begin
  FAccepted:=Accept;
  // Leave the asking state at once, so that the GUI does not ask a second time
  // before this thread has woken up
  // Сразу выходим из состояния запроса, чтобы интерфейс не спросил повторно,
  // пока этот поток не проснулся
  SetPhase(tpWaitingAccept);
  SetEvent(FAnswer);
end;

// Count a stored or failed file
// Учитывает сохранённый или неудавшийся файл
procedure TReceiveThread.CountFile(Success: Boolean);
begin
  if Success then
    Inc(FStored)
  else
    Inc(FFailed);
  EndFile(Success);
end;

// Remove the incomplete temporary file
// Удаляем недописанный временный файл
procedure TReceiveThread.DiscardFile;
begin
  if FFile <> INVALID_HANDLE_VALUE then
  begin
    CloseHandle(FFile);
    FFile:=INVALID_HANDLE_VALUE;
    DeleteFileW(PWideChar(LongPath(FTemp)));
  end;
  FInFile:=False;
end;

// DIR frame: create the folder
// Кадр DIR: создаёт папку
procedure TReceiveThread.MakeDir(Len: Integer);
var
  Name: WideString;
begin
  if FInFile then
    raise EProtocolError.Create('Folder inside a file');
  Name:=PayloadToName(FPayload, 0, Len);
  if IsSafeRelativeName(Name) then
    ForceDirsW(FDir + '\' + Name); // if it fails, its files are reported as failed / при неудаче файлы из неё считаются не переданными
end;

// FILE frame: open the temporary file
// Кадр FILE: открывает временный файл
procedure TReceiveThread.StartFile(Len: Integer);
var
  Info: TFileMsg;
  Name, Folder: WideString;
begin
  if FInFile or (Len < SizeOf(Info)) then
    raise EProtocolError.Create('Invalid file header');
  Move(FPayload[0], Info, SizeOf(Info));
  if Info.Size < 0 then
    raise EProtocolError.Create('Invalid file size');
  Name:=PayloadToName(FPayload, SizeOf(Info), Len);

  FInFile:=True;
  FRemaining:=Info.Size;
  FTime:=Info.Time;
  FCRC:=0;
  BeginFile(Info.Size);

  // The data is written to a temporary file; an existing file is only replaced
  // once the new one has arrived completely and passed the checksum
  // Данные пишутся во временный файл; существующий файл заменяется, только когда
  // новый получен полностью и прошёл проверку контрольной суммы
  FFileOk:=IsSafeRelativeName(Name);
  if not FFileOk then
    Exit;
  FTarget:=FDir + '\' + Name;
  Folder:=ParentDir(FTarget);
  // Short name of its own, so that long file names do not exceed the limit
  // Собственное короткое имя, чтобы длинные имена файлов не превысили ограничение
  FTemp:=Folder + '\~sf' + IntToHex(GetCurrentThreadId, 8) + '.part';
  if Folder <> FLastDir then
  begin
    if ForceDirsW(Folder) then
      FLastDir:=Folder;
  end;
  FFile:=CreateForWrite(FTemp);
  if FFile = INVALID_HANDLE_VALUE then
  begin
    FFileOk:=False;
    FDiskError:=GetLastError = ERROR_DISK_FULL;
  end;
end;

// DATA frame: write the block
// Кадр DATA: записывает блок
procedure TReceiveThread.WriteData(Len: Integer);
var
  Written: DWORD;
begin
  if not FInFile or (Len > FRemaining) then
    raise EProtocolError.Create('Unexpected file data');
  Dec(FRemaining, Len);
  if FFileOk then
  begin
    if FChecksum then
      FCRC:=UpdateCRC32(FCRC, FPayload[0], Len);
    if not WriteFile(FFile, FPayload[0], Len, Written, nil) or (Integer(Written) <> Len) then
    begin
      // A failing write (disk full, device removed) affects all further files
      // Ошибка записи (диск полон, устройство извлечено) затронет и все следующие файлы
      FDiskError:=True;
    end;
  end;
  AddBytes(Len);
end;

// FILE_END frame: check the CRC and replace the target
// Кадр FILE_END: проверяет CRC и заменяет целевой файл
procedure TReceiveThread.FinishFile(Len: Integer);
var
  CRC: LongWord;
  Success: Boolean;
  Time: TFileTime;
begin
  if not FInFile or (FRemaining <> 0) or (Len <> SizeOf(CRC)) then
    raise EProtocolError.Create('Incomplete file');
  Move(FPayload[0], CRC, SizeOf(CRC));
  Success:=False;
  if FFileOk then
  begin
    Time:=TFileTime(FTime);
    SetFileTime(FFile, nil, nil, @Time);
    Success:=CloseHandle(FFile) and (not FChecksum or (CRC = FCRC));
    FFile:=INVALID_HANDLE_VALUE;
    if Success then
      Success:=MoveFileExW(PWideChar(LongPath(FTemp)), PWideChar(LongPath(FTarget)),
        MOVEFILE_REPLACE_EXISTING);
    if not Success then
      DeleteFileW(PWideChar(LongPath(FTemp)));
  end;
  FInFile:=False;
  CountFile(Success);
end;

// Receive all frames up to DONE and report the result
// Принимает кадры до DONE и сообщает итог
function TReceiveThread.Transfer: TTransferOutcome;
var
  Start: TBeginMsg;
  Reply: TResultMsg;
  More: TMoreMsg;
  Len: Integer;
  Kind: Byte;
begin
  SetPhase(tpTransferring);
  if (ReadFrame(FSock, FPayload, Len, FSock.IdleTimeout) <> fkBegin) or
     (Len <> SizeOf(Start)) then
    raise EProtocolError.Create('Transfer header expected');
  Move(FPayload[0], Start, SizeOf(Start));
  SetTotals(Start.Files, Start.Bytes);
  FChecksum:=(Start.Flags and flagChecksum) <> 0;
  ForceDirsW(FDir);

  repeat
    CheckCancel;
    Kind:=ReadFrame(FSock, FPayload, Len, FSock.IdleTimeout);
    case Kind of
      fkDir: MakeDir(Len);
      fkFile: StartFile(Len);
      fkData: WriteData(Len);
      fkFileEnd: FinishFile(Len);
      fkFileCancel:
        begin
          DiscardFile;
          CountFile(False);
        end;
      fkMore: // the sender added files / отправитель добавил файлы
        begin
          if Len <> SizeOf(More) then
            raise EProtocolError.Create('Invalid totals');
          Move(FPayload[0], More, SizeOf(More));
          Start.Files:=More.Files;
          SetTotals(More.Files, More.Bytes);
        end;
      fkDone: Break;
      fkAbort:
        begin
          Result:=AbortOutcome(Len);
          Exit;
        end;
    else
      raise EProtocolError.Create('Unexpected message from the sender');
    end;
    if FDiskError then
    begin
      SendReason(FSock, fkAbort, abortDiskError);
      FSock.CloseGracefully;
      Result:=toDiskError;
      Exit;
    end;
  until False;

  if FInFile or (LongWord(FStored + FFailed) <> Start.Files) then
    raise EProtocolError.Create('File count does not match');

  SetPhase(tpFinishing);
  Reply.Stored:=FStored;
  Reply.Failed:=FFailed;
  SendFrame(FSock, fkResult, Reply, SizeOf(Reply));
  FSock.Flush;
  FSock.CloseGracefully;

  if FFailed = 0 then
    Result:=toSuccess
  else
    Result:=toWithErrors;
end;

// Handshake, confirmation, then the transfer
// Приветствие, подтверждение, затем передача
function TReceiveThread.Run: TTransferOutcome;
var
  Hello: THelloMsg;
  Len: Integer;
  Start: Cardinal;
begin
  try
    FSock:=TNetSocket.CreateAccepted(FHandle, @FCancelled);
  except
    closesocket(FHandle);
    raise;
  end;

  if (ReadFrame(FSock, FPayload, Len, HandshakeTimeout) <> fkHello) or
     (Len <> SizeOf(Hello)) then
    raise EProtocolError.Create('Unknown client');
  Move(FPayload[0], Hello, SizeOf(Hello));
  if (Hello.Magic <> ProtocolMagic) or (Hello.Version <> ProtocolVersion) then
  begin
    SendReason(FSock, fkReject, reasonVersion);
    FSock.CloseGracefully;
    raise EProtocolError.Create('Incompatible program version');
  end;

  if FBusy then
  begin
    SendReason(FSock, fkReject, reasonBusy);
    FSock.CloseGracefully;
    Result:=toBusy;
    Exit;
  end;

  if FAsk then
  begin
    FHostName:=HostNameOfIP(FIP);
    SetPhase(tpAsking);
    Start:=GetTickCount;
    while WaitForSingleObject(FAnswer, 100) = WAIT_TIMEOUT do
      if FSock.PeerClosed or (GetTickCount - Start > AnswerTimeout) then
        raise ENetError.Create('The sender gave up');
    CheckCancel;
    if not FAccepted then
    begin
      SendReason(FSock, fkReject, reasonDeclined);
      FSock.CloseGracefully;
      Result:=toRejected;
      Exit;
    end;
  end;

  SendSignal(FSock, fkAccept);
  FSock.Flush;

  try
    try
      Result:=Transfer;
    except
      on ENetCancelled do
      begin
        try
          // The read side raised, our output is on a frame boundary
          // Исключение возникло при чтении, наш исходящий поток стоит на границе кадра
          FCancelled:=False;
          SendReason(FSock, fkAbort, abortByUser);
          FSock.CloseGracefully;
        except
          on Exception do ;
        end;
        raise;
      end;
      on EProtocolError do
      begin
        try
          SendReason(FSock, fkAbort, abortProtocol);
          FSock.CloseGracefully;
        except
          on Exception do ;
        end;
        raise;
      end;
    end;
  finally
    DiscardFile;
  end;
end;

{ TListenerThread }

// Listen on the port and collect connections
// Слушает порт и собирает соединения
constructor TListenerThread.Create(Port: Word);
begin
  InitializeCriticalSection(FLock);
  FQueue:=TStringList.Create;
  FSocket:=INVALID_SOCKET;
  inherited Create(True);
  FSocket:=CreateListenSocket(Port); // on failure the thread is destroyed unstarted / при ошибке поток уничтожается незапущенным
  Resume;
end;

// Stop listening and close unused connections
// Прекращает прослушивание и закрывает неиспользованные соединения
destructor TListenerThread.Destroy;
var
  i: Integer;
begin
  inherited; // terminates and waits / завершает поток и ждёт его
  if FSocket <> INVALID_SOCKET then
    closesocket(FSocket);
  if FQueue <> nil then
    for i:=0 to FQueue.Count - 1 do
      closesocket(TSocket(FQueue.Objects[i]));
  FQueue.Free;
  DeleteCriticalSection(FLock);
end;

// Accept loop
// Цикл приёма соединений
procedure TListenerThread.Execute;
var
  Client: TSocket;
  IP: string;
begin
  while not Terminated do
  try
    Client:=AcceptClient(FSocket, 100, IP);
    if Client <> INVALID_SOCKET then
    begin
      EnterCriticalSection(FLock);
      FQueue.AddObject(IP, TObject(Client));
      LeaveCriticalSection(FLock);
    end;
  except
    Sleep(500); // e.g. the network stack is restarting / например, перезапускается сетевой стек
  end;
end;

// Hand the next connection over to the main thread
// Передаёт следующее соединение главному потоку
function TListenerThread.TakeConnection(var Socket: TSocket; var IP: string): Boolean;
begin
  EnterCriticalSection(FLock);
  Result:=FQueue.Count > 0;
  if Result then
  begin
    IP:=FQueue[0];
    Socket:=TSocket(FQueue.Objects[0]);
    FQueue.Delete(0);
  end;
  LeaveCriticalSection(FLock);
end;

end.
