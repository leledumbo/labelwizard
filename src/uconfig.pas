unit uConfig;

{$mode objfpc}{$H+}

{ Reads config.yaml: the label sizes with the templates offered for each, and
  the browser to use. }

interface

uses
  Classes, SysUtils;

type
  TLabelSize = class
  public
    Caption: string;
    WidthMM, HeightMM: Double;
    Templates: TStringList;
    constructor Create;
    destructor Destroy; override;
  end;

  { Sizes: Strings[] is the caption, Objects[] the owned TLabelSize }
  TConfig = class
  public
    Sizes: TStringList;
    Browser: string;
    constructor Create;
    destructor Destroy; override;
    procedure LoadFromFile(const AFileName: string);
  end;

implementation

uses
  fpyaml.data, uYaml;

constructor TLabelSize.Create;
begin
  inherited Create;
  Templates := TStringList.Create;
end;

destructor TLabelSize.Destroy;
begin
  Templates.Free;
  inherited Destroy;
end;

constructor TConfig.Create;
begin
  inherited Create;
  Sizes := TStringList.Create;
  Sizes.OwnsObjects := True;
end;

destructor TConfig.Destroy;
begin
  Sizes.Free;
  inherited Destroy;
end;

procedure ParseSize(const S: string; out W, H: Double);
var
  T: string;
  P: Integer;
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  T := LowerCase(StringReplace(S, ' ', '', [rfReplaceAll]));
  T := StringReplace(T, '*', 'x', [rfReplaceAll]);
  T := StringReplace(T, 'mm', '', [rfReplaceAll]);
  P := Pos('x', T);
  if (P = 0) or not TryStrToFloat(Copy(T, 1, P - 1), W, FS)
    or not TryStrToFloat(Copy(T, P + 1, MaxInt), H, FS)
    or (W <= 0) or (H <= 0) then
    raise Exception.CreateFmt(
      'Invalid label size "%s". Expected WIDTHxHEIGHT in mm, e.g. 100x150.', [S]);
end;

procedure AddTemplates(AList: TStrings; AData: TYAMLData);
var
  I: Integer;
  S: string;
begin
  if IsEmpty(AData) then
    Exit;
  if AData is TYAMLSequence then
  begin
    for I := 0 to AData.Count - 1 do
      AddTemplates(AList, AData[I]);
    Exit;
  end;
  S := TextOf(AData, 'A template name');
  if SameText(ExtractFileExt(S), '.html') then
    S := ChangeFileExt(S, '');
  AList.Add(S);
end;

procedure TConfig.LoadFromFile(const AFileName: string);
var
  Yaml: TYamlFile;
  SizesData: TYAMLData;
  Size: TLabelSize;
  I: Integer;
begin
  Sizes.Clear;
  Browser := '';
  Yaml := TYamlFile.Create(AFileName);
  try
    SizesData := Yaml.Section('sizes');
    if not (SizesData is TYAMLMapping) or (SizesData.Count = 0) then
      raise Exception.Create('There are no entries under "sizes:".');
    for I := 0 to SizesData.Count - 1 do
    begin
      Size := TLabelSize.Create;
      Size.Caption := KeyOf(TYAMLMapping(SizesData), I);
      Sizes.AddObject(Size.Caption, Size);
      ParseSize(Size.Caption, Size.WidthMM, Size.HeightMM);
      AddTemplates(Size.Templates, SizesData[I]);
    end;
    Browser := TextOf(Yaml.Section('browser'), '"browser"');
  finally
    Yaml.Free;
  end;
end;

end.
