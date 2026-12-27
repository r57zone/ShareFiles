program Project1;

uses
  Forms,
  uTray in 'uTray.pas',
  uNet in 'uNet.pas',
  uProtocol in 'uProtocol.pas',
  uFiles in 'uFiles.pas',
  uTransfer in 'uTransfer.pas',
  Unit1 in 'Unit1.pas' {Main},
  Unit2 in 'Unit2.pas' {ConnectionsForm},
  Unit3 in 'Unit3.pas' {SettingsForm};

{$R *.res}

// Create the forms and run the application
// Создание форм и запуск приложения
begin
  Application.Initialize;
  Application.CreateForm(TMain, Main);
  Application.CreateForm(TConnectionsForm, ConnectionsForm);
  Application.CreateForm(TSettingsForm, SettingsForm);
  Application.Run;
end.
