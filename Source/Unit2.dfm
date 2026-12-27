object ConnectionsForm: TConnectionsForm
  Left = 500
  Top = 122
  BorderIcons = [biSystemMenu, biMinimize]
  BorderStyle = bsSingle
  Caption = 'Connections'
  ClientHeight = 178
  ClientWidth = 248
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -11
  Font.Name = 'MS Sans Serif'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnCreate = FormCreate
  PixelsPerInch = 96
  TextHeight = 13
  object ListView: TListView
    Left = 8
    Top = 8
    Width = 233
    Height = 129
    Columns = <
      item
        AutoSize = True
        Caption = 'Name'
      end
      item
        AutoSize = True
        Caption = 'IP address'
      end>
    ReadOnly = True
    RowSelect = True
    TabOrder = 0
    ViewStyle = vsReport
    OnDblClick = ListViewDblClick
    OnMouseDown = ListViewMouseDown
  end
  object SelectBtn: TButton
    Left = 7
    Top = 144
    Width = 75
    Height = 25
    Caption = 'Select'
    TabOrder = 1
    OnClick = SelectBtnClick
  end
  object CancelBtn: TButton
    Left = 87
    Top = 144
    Width = 75
    Height = 25
    Caption = 'Cancel'
    TabOrder = 2
    OnClick = CancelBtnClick
  end
  object PopupMenu: TPopupMenu
    Left = 16
    Top = 32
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
