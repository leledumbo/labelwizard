unit uFields;

{$mode objfpc}{$H+}

{ Field definitions of a template, read from the YAML file next to it. }

interface

uses
  Classes, SysUtils, Contnrs;

type
  TFieldType = (ftText, ftTable);

  { An input field, or a column of a table field }
  TField = class
  public
    Name, Title, DefaultValue: string;
    FieldType: TFieldType;
    Lines: Integer;       // text: height of the input, 1 = single line
    Remember: Boolean;    // text: fill in again next time
    Columns: TObjectList; // table: of TField
    constructor Create;
    destructor Destroy; override;
  end;

{ Adds the fields defined in the file to AList, in file order }
procedure LoadFields(const AFileName: string; AList: TObjectList);

implementation

uses
  fpyaml.data, uYaml;

constructor TField.Create;
begin
  inherited Create;
  Lines := 1;
  Columns := TObjectList.Create(True);
end;

destructor TField.Destroy;
begin
  Columns.Free;
  inherited Destroy;
end;

{ Reads the fields of a file, or the entries below "columns:" of a table }
procedure ReadFields(AList: TObjectList; AData: TYAMLData; const AParent: string);
var
  IsColumn: Boolean;
  Map: TYAMLMapping;
  Field: TField;
  What: string;
  I, J: Integer;

  procedure ReadOption(const AKey: string; AValue: TYAMLData);
  var
    S: string;
  begin
    if (AKey = 'columns') and (Field.FieldType = ftTable) then
    begin
      ReadFields(Field.Columns, AValue, Field.Name);
      Exit;
    end;
    S := TextOf(AValue, Format('"%s" of %s', [AKey, What]));
    if AKey = 'label' then
    begin
      if S <> '' then
        Field.Title := S;
    end
    else if (AKey = 'default') and (Field.FieldType = ftText) then
      Field.DefaultValue := S
    else if (AKey = 'lines') and (Field.FieldType = ftText) and not IsColumn then
    begin
      if not TryStrToInt(S, Field.Lines) or (Field.Lines < 1) then
        raise Exception.CreateFmt('"lines" of %s must be a whole number from 1.', [What]);
    end
    else if (AKey = 'remember') and (Field.FieldType = ftText) and not IsColumn then
      case LowerCase(S) of
        'true', 'yes': Field.Remember := True;
        'false', 'no': Field.Remember := False;
      else
        raise Exception.CreateFmt('"remember" of %s must be true or false.', [What]);
      end
    else
      raise Exception.CreateFmt('Unknown option "%s" for %s.', [AKey, What]);
  end;

  procedure ReadType(AMap: TYAMLMapping);
  var
    K: Integer;
    S: string;
  begin
    S := '';
    for K := 0 to AMap.Count - 1 do
      if KeyOf(AMap, K) = 'type' then
        S := LowerCase(TextOf(AMap[K], '"type" of ' + What));
    case S of
      'text': Field.FieldType := ftText;
      'table': Field.FieldType := ftTable;
      '': raise Exception.CreateFmt('%s has no "type" (text or table).', [What]);
    else
      raise Exception.CreateFmt('Unknown type "%s" for %s. Use text or table.', [S, What]);
    end;
  end;

begin
  if IsEmpty(AData) then
    Exit;
  IsColumn := AParent <> '';
  if not (AData is TYAMLMapping) then
    if IsColumn then
      raise Exception.CreateFmt('"columns" of field "%s" must list names, ' +
        'each followed by a colon.', [AParent])
    else
      raise Exception.Create('Fields must be names, each followed by a colon.');
  Map := TYAMLMapping(AData);
  for I := 0 to Map.Count - 1 do
  begin
    Field := TField.Create;
    AList.Add(Field);
    Field.Name := KeyOf(Map, I);
    if IsColumn then
      What := Format('column "%s" of field "%s"', [Field.Name, AParent])
    else
      What := Format('field "%s"', [Field.Name]);
    if Field.Name = '' then
      raise Exception.Create('A field without a name.');
    for J := 0 to AList.Count - 2 do
      if TField(AList[J]).Name = Field.Name then
        raise Exception.CreateFmt('The %s is defined twice.', [What]);
    Field.Title := StringReplace(Field.Name, '_', ' ', [rfReplaceAll]);
    Field.Title[1] := UpCase(Field.Title[1]);

    if Map[I] is TYAMLMapping then
    begin
      if not IsColumn then
        ReadType(TYAMLMapping(Map[I]));
      for J := 0 to Map[I].Count - 1 do
        if IsColumn or (KeyOf(TYAMLMapping(Map[I]), J) <> 'type') then
          ReadOption(KeyOf(TYAMLMapping(Map[I]), J), Map[I][J]);
    end
    else if not IsEmpty(Map[I]) then
      raise Exception.CreateFmt('The options of %s must be "name: value" lines.', [What])
    else if not IsColumn then // a column needs no options, a field needs a type
      raise Exception.CreateFmt('%s has no "type" (text or table).', [What]);

    if (Field.FieldType = ftTable) and (Field.Columns.Count = 0) then
      raise Exception.CreateFmt('The table %s has no "columns".', [What]);
  end;
end;

procedure LoadFields(const AFileName: string; AList: TObjectList);
var
  Yaml: TYamlFile;
begin
  Yaml := TYamlFile.Create(AFileName);
  try
    ReadFields(AList, Yaml.Root, '');
  finally
    Yaml.Free;
  end;
end;

end.
