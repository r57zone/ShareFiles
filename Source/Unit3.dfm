object SettingsForm: TSettingsForm
  Left = 198
  Top = 359
  BorderIcons = [biSystemMenu, biMinimize]
  BorderStyle = bsSingle
  Caption = 'Settings'
  ClientHeight = 333
  ClientWidth = 250
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -11
  Font.Name = 'MS Sans Serif'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnCreate = FormCreate
  OnShow = FormShow
  PixelsPerInch = 96
  TextHeight = 13
  object PathReceiveFilesLbl: TLabel
    Left = 8
    Top = 8
    Width = 114
    Height = 13
    Caption = 'Folder for receiving files:'
  end
  object PortLbl: TLabel
    Left = 8
    Top = 56
    Width = 22
    Height = 13
    Caption = 'Port:'
  end
  object ReceiveAllowIPsLbl: TLabel
    Left = 8
    Top = 104
    Width = 184
    Height = 13
    Caption = 'Receive from these IPs without asking:'
  end
  object PathEdt: TEdit
    Left = 8
    Top = 24
    Width = 206
    Height = 21
    ReadOnly = True
    TabOrder = 2
  end
  object SelectFolderBtn: TButton
    Left = 218
    Top = 23
    Width = 25
    Height = 23
    Caption = '...'
    TabOrder = 3
    OnClick = SelectFolderBtnClick
  end
  object PortEdt: TEdit
    Left = 8
    Top = 72
    Width = 57
    Height = 21
    TabOrder = 4
  end
  object AllowIPLB: TListBox
    Left = 8
    Top = 120
    Width = 234
    Height = 97
    ItemHeight = 13
    TabOrder = 5
    OnMouseDown = AllowIPLBMouseDown
  end
  object OkBtn: TButton
    Left = 7
    Top = 300
    Width = 75
    Height = 25
    Caption = 'OK'
    TabOrder = 0
    OnClick = OkBtnClick
  end
  object CancelBtn: TButton
    Left = 87
    Top = 300
    Width = 75
    Height = 25
    Caption = 'Cancel'
    TabOrder = 1
    OnClick = CancelBtnClick
  end
  object TrayCB: TCheckBox
    Left = 8
    Top = 224
    Width = 17
    Height = 17
    TabOrder = 6
  end
  object TrayLbl: TLabel
    Left = 28
    Top = 226
    Width = 214
    Height = 26
    AutoSize = False
    Caption = 'Minimize the application to the notification area (tray)'
    WordWrap = True
    OnClick = TrayLblClick
  end
  object ChecksumCB: TCheckBox
    Left = 8
    Top = 260
    Width = 17
    Height = 17
    TabOrder = 7
  end
  object ChecksumLbl: TLabel
    Left = 28
    Top = 262
    Width = 214
    Height = 26
    AutoSize = False
    Caption = 'Verify sent files with a checksum (CRC32)'
    WordWrap = True
    OnClick = ChecksumLblClick
  end
  object PopupMenu1: TPopupMenu
    Left = 16
    Top = 128
    object AddBtn: TMenuItem
      Caption = 'Add'
      OnClick = AddBtnClick
    end
    object EditBtn: TMenuItem
      Caption = 'Edit'
      OnClick = EditBtnClick
    end
    object Line: TMenuItem
      Caption = '-'
    end
    object RemBtn: TMenuItem
      Caption = 'Remove'
      OnClick = RemBtnClick
    end
  end
end
