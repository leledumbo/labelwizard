unit uMain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Contnrs, Forms, Controls, Graphics, Dialogs, StdCtrls,
  ExtCtrls, Grids, fpjson, uConfig, uFields, uTemplate;

type

  { TMainForm }

  TMainForm = class(TForm)
    BottomPanel: TPanel;
    ConfigButton: TButton;
    FieldsBox: TScrollBox;
    PreviewButton: TButton;
    ReloadButton: TButton;
    SaveButton: TButton;
    SaveDialog: TSaveDialog;
    SizeCombo: TComboBox;
    SizeLabel: TLabel;
    StatusLabel: TLabel;
    TemplateCombo: TComboBox;
    TemplateLabel: TLabel;
    TopPanel: TPanel;
    procedure ConfigButtonClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure PreviewButtonClick(Sender: TObject);
    procedure ReloadButtonClick(Sender: TObject);
    procedure SaveButtonClick(Sender: TObject);
    procedure SizeComboChange(Sender: TObject);
    procedure TemplateComboChange(Sender: TObject);
  private
    FAppDir, FWorkDir: string;
    FConfig: TConfig;
    FTemplate: TLabelTemplate;
    FInputs: TFPList;      // input control per template field
    FValues: TJSONObject;  // everything typed so far, by field name
    FRemembered: TJSONObject;
    FBusy: Boolean;
    function TemplateDir: string;
    function CurrentSize: TLabelSize;
    procedure LoadConfig;
    procedure FillTemplates;
    procedure LoadTemplate;
    procedure ClearFields;
    procedure BuildFields;
    procedure AddRowClick(Sender: TObject);
    procedure DeleteRowClick(Sender: TObject);
    procedure SaveInputs;
    function GridToJson(AGrid: TStringGrid; AField: TField): TJSONArray;
    procedure LoadRemembered;
    procedure SaveRemembered;
    function MakePdf(const AFileName: string): Boolean;
    procedure SetStatus(const S: string; AIsError: Boolean = False);
    procedure OpenFile(const AFileName: string);
  end;

var
  MainForm: TMainForm;

implementation

{$R *.lfm}

uses
  {$IFDEF UNIX}BaseUnix,{$ENDIF}
  FileUtil, LCLIntf, uPdf;

const
  ConfigName = 'config.yaml';
  RememberedName = 'remembered.json';

procedure TMainForm.FormCreate(Sender: TObject);
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FWorkDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('labelwizard-%d-%d', [GetProcessID, GetTickCount64]);
  if not CreateDir(FWorkDir) then
    raise Exception.CreateFmt('Cannot create %s', [FWorkDir]);
  {$IFDEF UNIX}
  FpChmod(FWorkDir, &700); // labels hold personal data
  {$ENDIF}
  FConfig := TConfig.Create;
  FInputs := TFPList.Create;
  FValues := TJSONObject.Create;
  FRemembered := TJSONObject.Create;
  LoadRemembered;
  LoadConfig;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  FTemplate.Free;
  FConfig.Free;
  FInputs.Free;
  FValues.Free;
  FRemembered.Free;
  DeleteDirectory(FWorkDir, False);
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not FBusy;
end;

function TMainForm.TemplateDir: string;
begin
  Result := FAppDir + 'templates' + PathDelim;
end;

function TMainForm.CurrentSize: TLabelSize;
begin
  if SizeCombo.ItemIndex < 0 then
    Result := nil
  else
    Result := TLabelSize(FConfig.Sizes.Objects[SizeCombo.ItemIndex]);
end;

procedure TMainForm.SetStatus(const S: string; AIsError: Boolean);
begin
  StatusLabel.Caption := S;
  if AIsError then
    StatusLabel.Font.Color := clRed
  else
    StatusLabel.Font.Color := clDefault;
end;

{ Config and templates }

procedure TMainForm.LoadConfig;
var
  LastChoice: string;
begin
  SaveInputs;
  LastChoice := SizeCombo.Text;
  SizeCombo.Clear;
  try
    FConfig.LoadFromFile(FAppDir + ConfigName);
    SizeCombo.Items.Assign(FConfig.Sizes);
    SizeCombo.ItemIndex := SizeCombo.Items.IndexOf(LastChoice);
    if SizeCombo.ItemIndex < 0 then
      SizeCombo.ItemIndex := 0;
    FillTemplates;
  except
    on E: Exception do
    begin
      SizeCombo.Clear;
      TemplateCombo.Clear;
      ClearFields;
      SetStatus('Problem in ' + ConfigName + ': ' + E.Message, True);
    end;
  end;
end;

procedure TMainForm.FillTemplates;
var
  LastChoice: string;
begin
  LastChoice := TemplateCombo.Text;
  TemplateCombo.Items.Assign(CurrentSize.Templates);
  TemplateCombo.ItemIndex := TemplateCombo.Items.IndexOf(LastChoice);
  if (TemplateCombo.ItemIndex < 0) and (TemplateCombo.Items.Count > 0) then
    TemplateCombo.ItemIndex := 0;
  LoadTemplate;
end;

procedure TMainForm.LoadTemplate;
begin
  SaveInputs;
  ClearFields;
  if TemplateCombo.ItemIndex < 0 then
  begin
    SetStatus('No templates are listed for this size in ' + ConfigName + '.', True);
    Exit;
  end;
  try
    FTemplate := TLabelTemplate.Create(TemplateDir + TemplateCombo.Text);
    BuildFields;
    SetStatus('');
  except
    on E: Exception do
      SetStatus(E.Message, True);
  end;
end;

procedure TMainForm.SizeComboChange(Sender: TObject);
begin
  FillTemplates;
end;

procedure TMainForm.TemplateComboChange(Sender: TObject);
begin
  LoadTemplate;
end;

procedure TMainForm.ReloadButtonClick(Sender: TObject);
begin
  LoadConfig;
end;

procedure TMainForm.ConfigButtonClick(Sender: TObject);
begin
  OpenFile(FAppDir + ConfigName);
end;

procedure TMainForm.OpenFile(const AFileName: string);
begin
  if not OpenDocument(AFileName) then
    SetStatus('No program is set up to open ' + AFileName, True);
end;

{ Input form }

procedure TMainForm.ClearFields;
begin
  FInputs.Clear;
  while FieldsBox.ControlCount > 0 do
    FieldsBox.Controls[0].Free;
  FreeAndNil(FTemplate);
  PreviewButton.Enabled := False;
  SaveButton.Enabled := False;
end;

procedure TMainForm.BuildFields;
var
  NextTop: Integer;

  procedure Place(AControl: TControl; ASpaceTop: Integer);
  begin
    AControl.Parent := FieldsBox;
    AControl.Align := alTop;
    AControl.BorderSpacing.Left := Scale96ToForm(10);
    AControl.BorderSpacing.Right := Scale96ToForm(10);
    AControl.BorderSpacing.Top := Scale96ToForm(ASpaceTop);
    AControl.Top := NextTop; // alTop controls stack in order of Top
    Inc(NextTop, 1000);
  end;

  function ValueOf(AField: TField): string;
  begin
    Result := AField.DefaultValue;
    if AField.Remember then
      Result := FRemembered.Get(AField.Name, Result);
    Result := FValues.Get(AField.Name, Result);
  end;

  procedure AddTable(AField: TField);
  var
    Grid: TStringGrid;
    Buttons: TPanel;
    Button: TButton;
    Column: TField;
    Rows: TJSONData;
    I, J: Integer;
  begin
    Grid := TStringGrid.Create(FieldsBox);
    Grid.FixedCols := 0;
    Grid.ColCount := AField.Columns.Count;
    Grid.RowCount := 4;
    Grid.Options := Grid.Options + [goEditing, goTabs, goAlwaysShowEditor] -
      [goRangeSelect];
    Grid.AutoFillColumns := True;
    Grid.Constraints.MinHeight := Scale96ToForm(130);
    Grid.Height := Scale96ToForm(150);
    for I := 0 to AField.Columns.Count - 1 do
    begin
      Column := TField(AField.Columns[I]);
      with Grid.Columns.Add do
      begin
        Title.Caption := Column.Title;
        if Column.DefaultValue <> '' then
          Title.Caption := Format('%s (blank = %s)', [Column.Title, Column.DefaultValue]);
        // the first column usually holds the longest text
        if I = 0 then
          SizePriority := 2
        else
        begin
          SizePriority := 0;
          Width := Scale96ToForm(150);
        end;
      end;
    end;
    Rows := FValues.Find(AField.Name);
    if Rows is TJSONArray then
    begin
      if Rows.Count + 1 > Grid.RowCount then
        Grid.RowCount := Rows.Count + 1;
      for I := 0 to Rows.Count - 1 do
        for J := 0 to AField.Columns.Count - 1 do
          Grid.Cells[J, I + 1] :=
            TJSONObject(Rows.Items[I]).Get(TField(AField.Columns[J]).Name, '');
    end;
    Place(Grid, 2);
    FInputs.Add(Grid);

    Buttons := TPanel.Create(FieldsBox);
    Buttons.BevelOuter := bvNone;
    Buttons.AutoSize := True;
    Button := TButton.Create(Buttons);
    Button.Caption := 'Add row';
    Button.AutoSize := True;
    Button.Align := alLeft;
    Button.Tag := PtrInt(Grid);
    Button.OnClick := @AddRowClick;
    Button.Parent := Buttons;
    Button := TButton.Create(Buttons);
    Button.Caption := 'Delete row';
    Button.AutoSize := True;
    Button.Left := 1000;
    Button.Align := alLeft;
    Button.BorderSpacing.Left := Scale96ToForm(8);
    Button.Tag := PtrInt(Grid);
    Button.OnClick := @DeleteRowClick;
    Button.Parent := Buttons;
    Place(Buttons, 4);
  end;

var
  I: Integer;
  Field: TField;
  Title: TLabel;
  Edit: TEdit;
  Memo: TMemo;
begin
  NextTop := 0;
  FieldsBox.DisableAutoSizing;
  try
    for I := 0 to FTemplate.FieldCount - 1 do
    begin
      Field := FTemplate.Fields[I];
      Title := TLabel.Create(FieldsBox);
      Title.ShowAccelChar := False;
      Title.Caption := Field.Title;
      Place(Title, 8);
      if Field.FieldType = ftTable then
        AddTable(Field)
      else if Field.Lines > 1 then
      begin
        Memo := TMemo.Create(FieldsBox);
        Memo.ScrollBars := ssAutoVertical;
        Memo.Height := Scale96ToForm(14 + 18 * Field.Lines);
        Memo.WantTabs := False;
        Memo.Text := ValueOf(Field);
        Place(Memo, 2);
        FInputs.Add(Memo);
      end
      else
      begin
        Edit := TEdit.Create(FieldsBox);
        Edit.Text := ValueOf(Field);
        Place(Edit, 2);
        FInputs.Add(Edit);
      end;
    end;
  finally
    FieldsBox.EnableAutoSizing;
  end;
  FieldsBox.VertScrollBar.Position := 0;
  PreviewButton.Enabled := True;
  SaveButton.Enabled := True;
end;

procedure TMainForm.AddRowClick(Sender: TObject);
var
  Grid: TStringGrid;
begin
  Grid := TStringGrid(TButton(Sender).Tag);
  Grid.RowCount := Grid.RowCount + 1;
  Grid.Row := Grid.RowCount - 1;
  Grid.Col := 0;
  Grid.SetFocus;
end;

procedure TMainForm.DeleteRowClick(Sender: TObject);
var
  Grid: TStringGrid;
begin
  Grid := TStringGrid(TButton(Sender).Tag);
  if Grid.RowCount > 2 then
    Grid.DeleteRow(Grid.Row)
  else
    Grid.Rows[1].Clear;
end;

function TMainForm.GridToJson(AGrid: TStringGrid; AField: TField): TJSONArray;
var
  Row: TJSONObject;
  I, J: Integer;
  S: string;
  Used: Boolean;
begin
  Result := TJSONArray.Create;
  for I := 1 to AGrid.RowCount - 1 do
  begin
    Row := TJSONObject.Create;
    Used := False;
    for J := 0 to AField.Columns.Count - 1 do
    begin
      S := Trim(AGrid.Cells[J, I]);
      Used := Used or (S <> '');
      if S = '' then
        S := TField(AField.Columns[J]).DefaultValue;
      Row.Strings[TField(AField.Columns[J]).Name] := S;
    end;
    if Used then
      Result.Add(Row)
    else
      Row.Free;
  end;
end;

{ Copies the input controls into FValues }
procedure TMainForm.SaveInputs;
var
  I: Integer;
  Field: TField;
  Input: TControl;
begin
  for I := 0 to FInputs.Count - 1 do
  begin
    Field := FTemplate.Fields[I];
    Input := TControl(FInputs[I]);
    FValues.Delete(Field.Name);
    if Input is TStringGrid then
      FValues.Add(Field.Name, GridToJson(TStringGrid(Input), Field))
    else
      FValues.Add(Field.Name, Trim(TCustomEdit(Input).Text));
  end;
end;

procedure TMainForm.LoadRemembered;
var
  F: TFileStream;
  Data: TJSONData;
begin
  if not FileExists(FAppDir + RememberedName) then
    Exit;
  try
    F := TFileStream.Create(FAppDir + RememberedName, fmOpenRead or fmShareDenyNone);
    try
      Data := GetJSON(F);
    finally
      F.Free;
    end;
    if Data is TJSONObject then
    begin
      FRemembered.Free;
      FRemembered := TJSONObject(Data);
    end
    else
      Data.Free;
  except
    // only a convenience: a damaged file means starting with empty fields
  end;
end;

procedure TMainForm.SaveRemembered;
var
  I: Integer;
  Field: TField;
  IsChanged: Boolean;
  Lines: TStringList;
begin
  IsChanged := False;
  for I := 0 to FTemplate.FieldCount - 1 do
  begin
    Field := FTemplate.Fields[I];
    if Field.Remember and (Field.FieldType = ftText) and
      (FRemembered.Get(Field.Name, '') <> FValues.Get(Field.Name, '')) then
    begin
      FRemembered.Strings[Field.Name] := FValues.Get(Field.Name, '');
      IsChanged := True;
    end;
  end;
  if not IsChanged then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := FRemembered.FormatJSON;
    Lines.SaveToFile(FAppDir + RememberedName);
  finally
    Lines.Free;
  end;
end;

{ Output }

function TMainForm.MakePdf(const AFileName: string): Boolean;
var
  Pages: Integer;
begin
  Result := False;
  SaveInputs;
  FBusy := True;
  Enabled := False;
  Screen.Cursor := crHourGlass;
  SetStatus('Making the PDF...');
  try
    try
      Pages := HtmlToPdf(FTemplate.Render(FValues), TemplateDir, FWorkDir,
        FindBrowser(FConfig.Browser), AFileName, CurrentSize.WidthMM,
        CurrentSize.HeightMM, @Application.ProcessMessages);
      Result := True;
      if Pages > 1 then
        SetStatus(Format('The text does not fit on one label: the PDF has %d labels.',
          [Pages]), True)
      else
        SetStatus('PDF ready.');
      SaveRemembered;
    except
      on E: Exception do
        SetStatus(E.Message, True);
    end;
  finally
    Screen.Cursor := crDefault;
    Enabled := True;
    FBusy := False;
  end;
end;

procedure TMainForm.PreviewButtonClick(Sender: TObject);
var
  FileName: string;
begin
  FileName := IncludeTrailingPathDelimiter(FWorkDir) + 'preview.pdf';
  if MakePdf(FileName) then
    OpenFile(FileName);
end;

procedure TMainForm.SaveButtonClick(Sender: TObject);
begin
  if SaveDialog.FileName = '' then
    SaveDialog.FileName := 'label.pdf';
  if SaveDialog.Execute and MakePdf(SaveDialog.FileName) then
    OpenFile(SaveDialog.FileName);
end;

end.
