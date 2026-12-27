unit uProtocol;

// ShareFiles protocol 3
//
// Every message is a frame:   [kind: 1 byte][payload length: 4 bytes LE][payload]
//
//   sender                                receiver
//   HELLO (magic, version)        ->
//                                 <-      ACCEPT | REJECT (reason)
//   BEGIN (files, dirs, bytes)    ->
//   DIR (name)                    ->
//   FILE (size, time, name)       ->
//   DATA (up to 64 KB) ...        ->
//   FILE_END (CRC32)              ->      (FILE_CANCEL instead if unreadable)
//   ...                                   (no per-file acknowledgement)
//   MORE (files, dirs, bytes)     ->      new totals: files were added meanwhile
//   DONE                          ->
//                                 <-      RESULT (files stored, files failed)
//
// Either side may send ABORT (reason) at any time between two frames.
// Names are relative paths in UTF-16LE. All integers are little-endian.
// Протокол ShareFiles 3 (MORE - новые итоги: во время передачи добавлены файлы): каждое сообщение - это кадр [тип: 1 байт][длина: 4 байта][данные].
// Отправитель шлёт HELLO и ждёт ACCEPT или REJECT, затем BEGIN, для каждой папки DIR,
// для каждого файла FILE, DATA..., FILE_END (или FILE_CANCEL) без подтверждения по файлам,
// в конце DONE; получатель отвечает RESULT. ABORT можно послать между любыми кадрами.
// Имена - относительные пути в UTF-16LE, числа - little-endian.

interface

uses
  Windows, SysUtils, uNet;

const
  ProtocolMagic = $32544653; // 'SFT2'
  ProtocolVersion = 3;

  // Frame kinds
  // Типы кадров
  fkHello      = 1;
  fkAccept     = 2;
  fkReject     = 3;
  fkBegin      = 4;
  fkDir        = 5;
  fkFile       = 6;
  fkData       = 7;
  fkFileEnd    = 8;
  fkFileCancel = 9;
  fkDone       = 10;
  fkResult     = 11;
  fkAbort      = 12;
  fkMore       = 13;

  // Reasons of REJECT
  // Причины REJECT
  reasonDeclined = 1;
  reasonBusy     = 2;
  reasonVersion  = 3;

  // Reasons of ABORT
  // Причины ABORT
  abortByUser    = 1;
  abortDiskError = 2;
  abortProtocol  = 3;

  // Size limits
  // Ограничения размеров
  // Flags of BEGIN
  // Флаги кадра BEGIN
  flagChecksum = 1;

  DataChunkSize = 64 * 1024;
  MaxPayload = DataChunkSize + 1024;
  MaxNameChars = 30000;

type
  EProtocolError = class(Exception);

  THelloMsg = packed record
    Magic: LongWord;
    Version: Word;
  end;

  TBeginMsg = packed record
    Files: LongWord;
    Dirs: LongWord;
    Bytes: Int64;
    Flags: LongWord;
  end;

  TMoreMsg = packed record // new totals of the transfer / новые итоги передачи
    Files: LongWord;
    Dirs: LongWord;
    Bytes: Int64;
  end;

  TFileMsg = packed record // followed by the name / далее следует имя
    Size: Int64;
    Time: Int64;           // FILETIME (UTC) of the last modification / время изменения, FILETIME (UTC)
  end;

  TResultMsg = packed record
    Stored: LongWord;
    Failed: LongWord;
  end;

  // Buffer that holds one frame payload
  TPayload = array[0..MaxPayload - 1] of Byte;

procedure SendFrame(Sock: TNetSocket; Kind: Byte; const Data; Len: Integer);
procedure SendSignal(Sock: TNetSocket; Kind: Byte);
procedure SendReason(Sock: TNetSocket; Kind, Reason: Byte);
function ReadFrame(Sock: TNetSocket; var Payload: TPayload; var Len: Integer;
  TimeoutMs: Cardinal): Byte;
procedure SendName(Sock: TNetSocket; Kind: Byte; const Prefix; PrefixLen: Integer;
  const Name: WideString);
function PayloadToName(const Payload: TPayload; Offset, Len: Integer): WideString;
function UpdateCRC32(CRC: LongWord; const Data; Len: Integer): LongWord;

implementation

type
  TFrameHeader = packed record
    Kind: Byte;
    Len: LongWord;
  end;

var
  CRCTable: array[0..3, 0..255] of LongWord;

// Send one frame: header and payload
// Отправляет один кадр: заголовок и данные
procedure SendFrame(Sock: TNetSocket; Kind: Byte; const Data; Len: Integer);
var
  Header: TFrameHeader;
begin
  Header.Kind:=Kind;
  Header.Len:=Len;
  Sock.Write(Header, SizeOf(Header));
  if Len > 0 then
    Sock.Write(Data, Len);
end;

// Send a frame without payload
// Отправляет кадр без данных
procedure SendSignal(Sock: TNetSocket; Kind: Byte);
var
  Dummy: Byte;
begin
  Dummy:=0;
  SendFrame(Sock, Kind, Dummy, 0);
end;

// Send REJECT or ABORT with its reason, immediately
// Сразу отправляет REJECT или ABORT с причиной
procedure SendReason(Sock: TNetSocket; Kind, Reason: Byte);
begin
  SendFrame(Sock, Kind, Reason, 1);
  Sock.Flush;
end;

// Read and check one frame; returns its kind
// Читает и проверяет один кадр; возвращает его тип
function ReadFrame(Sock: TNetSocket; var Payload: TPayload; var Len: Integer;
  TimeoutMs: Cardinal): Byte;
var
  Header: TFrameHeader;
begin
  Sock.Read(Header, SizeOf(Header), TimeoutMs);
  if (Header.Len > MaxPayload) or (Header.Kind < fkHello) or (Header.Kind > fkMore) then
    raise EProtocolError.Create('Invalid data received (incompatible program version?)');
  Len:=Header.Len;
  if Len > 0 then
    Sock.Read(Payload[0], Len, TimeoutMs);
  Result:=Header.Kind;
end;

// Frame made of a fixed part followed by a UTF-16 name
// Кадр из фиксированной части и имени в UTF-16
procedure SendName(Sock: TNetSocket; Kind: Byte; const Prefix; PrefixLen: Integer;
  const Name: WideString);
var
  Buf: array of Byte;
  NameBytes: Integer;
begin
  NameBytes:=Length(Name) * SizeOf(WideChar);
  SetLength(Buf, PrefixLen + NameBytes);
  if PrefixLen > 0 then
    Move(Prefix, Buf[0], PrefixLen);
  if NameBytes > 0 then
    Move(Pointer(Name)^, Buf[PrefixLen], NameBytes);
  SendFrame(Sock, Kind, Buf[0], Length(Buf));
end;

// Extract the name from a payload
// Извлекает имя из данных кадра
function PayloadToName(const Payload: TPayload; Offset, Len: Integer): WideString;
var
  Chars: Integer;
begin
  Chars:=(Len - Offset) div SizeOf(WideChar);
  if (Len < Offset) or (Chars > MaxNameChars) then
    raise EProtocolError.Create('Invalid name received');
  SetLength(Result, Chars);
  if Chars > 0 then
    Move(Payload[Offset], Pointer(Result)^, Chars * SizeOf(WideChar));
end;

{$IFOPT Q+}{$DEFINE RESTORE_Q}{$Q-}{$ENDIF}
{$IFOPT R+}{$DEFINE RESTORE_R}{$R-}{$ENDIF}

// CRC32. Start with CRC = 0, feed the chunks one after another
// CRC32. Начинать с CRC = 0 и передавать блоки по очереди
function UpdateCRC32(CRC: LongWord; const Data; Len: Integer): LongWord;
var
  P: PByte;
  C: LongWord;
begin
  C:=CRC xor $FFFFFFFF;
  P:=PByte(@Data);
  // Four bytes per step ("slicing-by-4"), several times faster than byte by byte
  // По четыре байта за шаг ("slicing-by-4"), в несколько раз быстрее побайтного расчёта
  while Len >= 4 do begin
    C:=C xor PDWORD(P)^;
    C:=CRCTable[3, C and $FF] xor CRCTable[2, (C shr 8) and $FF] xor
      CRCTable[1, (C shr 16) and $FF] xor CRCTable[0, C shr 24];
    Inc(P, 4);
    Dec(Len, 4);
  end;
  while Len > 0 do begin
    C:=CRCTable[0, Byte(C xor P^)] xor (C shr 8);
    Inc(P);
    Dec(Len);
  end;
  Result:=C xor $FFFFFFFF;
end;


// Lookup table for CRC32
// Таблица для расчёта CRC32
procedure BuildCRCTable;
var
  i, j: Integer;
  C: LongWord;
begin
  for i:=0 to 255 do begin
    C:=i;
    for j:=1 to 8 do
      if (C and 1) <> 0 then
        C:=(C shr 1) xor $EDB88320
      else
        C:=C shr 1;
    CRCTable[0, i]:=C;
  end;
  for i:=0 to 255 do
    for j:=1 to 3 do
      CRCTable[j, i]:=CRCTable[0, CRCTable[j - 1, i] and $FF] xor (CRCTable[j - 1, i] shr 8);
end;

{$IFDEF RESTORE_Q}{$Q+}{$ENDIF}
{$IFDEF RESTORE_R}{$R+}{$ENDIF}

initialization
  BuildCRCTable;

end.
