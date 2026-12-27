unit uFiles;

// Unicode file system helpers (Delphi 7 RTL is ANSI only, so we call the W API),
// path validation and the scanner for the files to be sent.
// Работа с файлами в Unicode (RTL Delphi 7 только ANSI, поэтому вызываем W-функции API),
// проверка путей и сканер отправляемых файлов.

interface

uses
  Windows, SysUtils, Classes, uNet;

type
  TWideStringArray = array of WideString;

  TSendItem = class
  public
    FullName: WideString;
    RelName: WideString;
    IsDir: Boolean;
    Size: Int64;
  end;

  // Called regularly while folders are scanned
  // Регулярно вызывается во время обхода папок
  TScanStep = procedure of object;

  TSendList = class
  private
    FItems: TList;
    FCancel: PCancelFlag;
    FOnStep: TScanStep;
    procedure Add(const FullName, RelName: WideString; IsDir: Boolean; Size: Int64);
    procedure ScanDir(const FullName, RelName: WideString);
    function GetItem(Index: Integer): TSendItem;
    function GetCount: Integer;
  public
    Files, Dirs, Errors: Integer;
    TotalBytes: Int64;
    constructor Create(ACancel: PCancelFlag);
    destructor Destroy; override;
    procedure AddPath(const Path: WideString);
    property OnStep: TScanStep read FOnStep write FOnStep;
    property Count: Integer read GetCount;
    property Items[Index: Integer]: TSendItem read GetItem; default;
  end;

function LongPath(const Path: WideString): WideString;
function IsSafeRelativeName(const Name: WideString): Boolean;
function DirExistsW(const Path: WideString): Boolean;
function ForceDirsW(const Path: WideString): Boolean;
function ParentDir(const Path: WideString): WideString;
function OpenForRead(const Path: WideString): THandle;
function CreateForWrite(const Path: WideString): THandle;
function HandleSizeAndTime(Handle: THandle; var Size, Time: Int64): Boolean;

implementation

const
  // Not declared in the Windows unit of Delphi 7
  // Не объявлено в модуле Windows в Delphi 7
  AttrReparsePoint = $00000400;

// Paths close to MAX_PATH need the \\?\ prefix
// Путям, близким к MAX_PATH, нужен префикс \\?\
function LongPath(const Path: WideString): WideString;
begin
  if (Length(Path) < 240) or (Copy(Path, 1, 4) = '\\?\') then
    Result:=Path
  else if Copy(Path, 1, 2) = '\\' then
    Result:='\\?\UNC\' + Copy(Path, 3, MaxInt)
  else
    Result:='\\?\' + Path;
end;

// Device names such as CON or COM1
// Имена устройств вроде CON или COM1
function IsReservedName(const Part: WideString): Boolean;
var
  Base: string;
  Dot: Integer;
begin
  Base:=string(Part); // only compared with ASCII names / сравнивается только с ASCII-именами
  Dot:=Pos('.', Base);
  if Dot > 0 then
    SetLength(Base, Dot - 1);
  Base:=UpperCase(TrimRight(Base));
  Result:=(Base = 'CON') or (Base = 'PRN') or (Base = 'AUX') or (Base = 'NUL') or
    ((Length(Base) = 4) and ((Copy(Base, 1, 3) = 'COM') or (Copy(Base, 1, 3) = 'LPT')) and
     (Base[4] in ['1'..'9']));
end;

// A received name must stay inside the target folder
// Полученное имя не должно выводить за пределы папки назначения
function IsSafeRelativeName(const Name: WideString): Boolean;
var
  i, Start: Integer;
  Part: WideString;
  C: Word;
begin
  Result:=False;
  if (Name = '') or (Length(Name) > 30000) then
    Exit;
  Start:=1;
  for i:=1 to Length(Name) + 1 do
  begin
    if i <= Length(Name) then
      C:=Ord(Name[i])
    else
      C:=Ord('\');
    if (C < 32) or (C = Ord(':')) or (C = Ord('/')) or (C = Ord('<')) or (C = Ord('>')) or
       (C = Ord('"')) or (C = Ord('|')) or (C = Ord('?')) or (C = Ord('*')) then
      Exit;
    if C = Ord('\') then
    begin
      Part:=Copy(Name, Start, i - Start);
      // Rejects empty parts, "." and ".." as well as names Windows would alter
      // Отклоняем пустые части, "." и "..", а также имена, которые Windows изменила бы
      if (Part = '') or (Part[Length(Part)] = '.') or (Part[Length(Part)] = ' ') or
         IsReservedName(Part) then
        Exit;
      Start:=i + 1;
    end;
  end;
  Result:=True;
end;

// Does the folder exist?
// Существует ли папка?
function DirExistsW(const Path: WideString): Boolean;
var
  Attr: DWORD;
begin
  Attr:=GetFileAttributesW(PWideChar(LongPath(Path)));
  Result:=(Attr <> $FFFFFFFF) and (Attr and FILE_ATTRIBUTE_DIRECTORY <> 0);
end;

// Path without its last part
// Путь без последней части
function ParentDir(const Path: WideString): WideString;
var
  i: Integer;
begin
  i:=Length(Path);
  while (i > 0) and (Path[i] <> '\') do
    Dec(i);
  Result:=Copy(Path, 1, i - 1);
end;

// Create the folder including all parent folders
// Создаёт папку вместе со всеми родительскими
function ForceDirsW(const Path: WideString): Boolean;
var
  Parent: WideString;
begin
  if (Path = '') or ((Length(Path) = 2) and (Path[2] = ':')) or DirExistsW(Path) then
  begin
    Result:=True;
    Exit;
  end;
  Parent:=ParentDir(Path);
  Result:=(Parent <> Path) and ForceDirsW(Parent) and
    (CreateDirectoryW(PWideChar(LongPath(Path)), nil) or DirExistsW(Path));
end;

// Open a file for sending
// Открывает файл для отправки
function OpenForRead(const Path: WideString): THandle;
begin
  Result:=CreateFileW(PWideChar(LongPath(Path)), GENERIC_READ, FILE_SHARE_READ, nil,
    OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, 0);
end;

// Create a file for receiving
// Создаёт файл для приёма
function CreateForWrite(const Path: WideString): THandle;
begin
  Result:=CreateFileW(PWideChar(LongPath(Path)), GENERIC_WRITE, 0, nil,
    CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL or FILE_FLAG_SEQUENTIAL_SCAN, 0);
end;

// Size and modification time of an open file
// Размер и время изменения открытого файла
function HandleSizeAndTime(Handle: THandle; var Size, Time: Int64): Boolean;
var
  Info: TByHandleFileInformation;
begin
  Result:=GetFileInformationByHandle(Handle, Info);
  if Result then
  begin
    Size:=(Int64(Info.nFileSizeHigh) shl 32) or Int64(Info.nFileSizeLow);
    Time:=Int64(Info.ftLastWriteTime);
  end;
end;

// List of everything that has to be sent
// Список всего, что нужно отправить
constructor TSendList.Create(ACancel: PCancelFlag);
begin
  inherited Create;
  FCancel:=ACancel;
  FItems:=TList.Create;
end;

// Free all list items
// Освобождает элементы списка
destructor TSendList.Destroy;
var
  i: Integer;
begin
  for i:=0 to FItems.Count - 1 do
    TSendItem(FItems[i]).Free;
  FItems.Free;
  inherited;
end;

// Item by index
// Элемент по номеру
function TSendList.GetItem(Index: Integer): TSendItem;
begin
  Result:=TSendItem(FItems[Index]);
end;

// Number of items
// Количество элементов
function TSendList.GetCount: Integer;
begin
  Result:=FItems.Count;
end;

// Append an item and update the totals
// Добавляет элемент и обновляет итоги
procedure TSendList.Add(const FullName, RelName: WideString; IsDir: Boolean; Size: Int64);
var
  Item: TSendItem;
begin
  Item:=TSendItem.Create;
  Item.FullName:=FullName;
  Item.RelName:=RelName;
  Item.IsDir:=IsDir;
  Item.Size:=Size;
  FItems.Add(Item);
  if IsDir then
    Inc(Dirs)
  else
  begin
    Inc(Files);
    Inc(TotalBytes, Size);
  end;
end;

// Add a folder with all its contents
// Добавляет папку со всем содержимым
procedure TSendList.ScanDir(const FullName, RelName: WideString);
var
  Data: TWin32FindDataW;
  Find: THandle;
  Name: WideString;
begin
  Add(FullName, RelName, True, 0);
  Find:=FindFirstFileW(PWideChar(LongPath(FullName + '\*')), Data);
  if Find = INVALID_HANDLE_VALUE then
  begin
    if GetLastError <> ERROR_FILE_NOT_FOUND then
      Inc(Errors);
    Exit;
  end;
  try
    repeat
      if FCancel^ then
        Exit;
      if Assigned(FOnStep) then
        FOnStep;
      Name:=PWideChar(@Data.cFileName[0]);
      if (Name = '.') or (Name = '..') then
        Continue;
      // Attributes are bit flags: a directory may also be hidden, read-only ...
      // Атрибуты - это битовые флаги: папка может быть ещё и скрытой, только для чтения ...
      if Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY = 0 then
        Add(FullName + '\' + Name, RelName + '\' + Name, False,
          (Int64(Data.nFileSizeHigh) shl 32) or Int64(Data.nFileSizeLow))
      else if Data.dwFileAttributes and AttrReparsePoint = 0 then
        ScanDir(FullName + '\' + Name, RelName + '\' + Name); // junctions could loop / точки соединения могут зациклить обход
    until not FindNextFileW(Find, Data);
    if GetLastError <> ERROR_NO_MORE_FILES then
      Inc(Errors);
  finally
    Windows.FindClose(Find);
  end;
end;

// Add one dropped file, folder or drive
// Добавляет перетащенный файл, папку или диск
procedure TSendList.AddPath(const Path: WideString);
var
  Clean, Name: WideString;
  Data: TWin32FindDataW;
  Find: THandle;
  i: Integer;
begin
  Clean:=Path;
  while (Clean <> '') and (Clean[Length(Clean)] = '\') do
    SetLength(Clean, Length(Clean) - 1);
  i:=Length(Clean);
  while (i > 0) and (Clean[i] <> '\') do
    Dec(i);
  Name:=Copy(Clean, i + 1, MaxInt);

  if (Length(Name) = 2) and (Name[2] = ':') then // a whole drive / диск целиком
  begin
    ScanDir(Clean, Copy(Name, 1, 1));
    Exit;
  end;

  Find:=FindFirstFileW(PWideChar(LongPath(Clean)), Data);
  if Find = INVALID_HANDLE_VALUE then
  begin
    Inc(Errors);
    Exit;
  end;
  Windows.FindClose(Find);
  if Data.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
    ScanDir(Clean, Name)
  else
    Add(Clean, Name, False, (Int64(Data.nFileSizeHigh) shl 32) or Int64(Data.nFileSizeLow));
end;

end.
