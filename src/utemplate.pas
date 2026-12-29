unit uTemplate;

{$mode objfpc}{$H+}

{ A template is two files of the same name: NAME.yaml defines the fields to fill
  in (see uFields), NAME.html is the label. The HTML refers to the fields:

    [[name]]                    value of a text field
    [[#items]] ... [[/items]]   repeated for every row of a table field; inside,
                                [[name]] is a column of that table

  written with curly braces instead of square ones.
  HTML comments are removed before parsing.

  This is deliberately a subset of Mustache. Keep it that way: if templates ever
  need more, switch to fcl-mustache (fpmustache) instead of extending this. }

interface

uses
  Classes, SysUtils, Contnrs, fpjson, uFields;

type
  TLabelTemplate = class
  private
    FHtml: string;
    FYamlName: string;
    FFields: TObjectList; // of TField
    function GetField(AIndex: Integer): TField;
    function GetFieldCount: Integer;
    procedure CheckTags;
    function RenderPart(const S: string; AData: TJSONObject): string;
  public
    { ABaseName: path of the template without extension }
    constructor Create(const ABaseName: string);
    destructor Destroy; override;
    { AData: string per text field, array of objects per table field }
    function Render(AData: TJSONObject): string;
    property FieldCount: Integer read GetFieldCount;
    property Fields[AIndex: Integer]: TField read GetField;
  end;

implementation

uses
  StrUtils;

function LoadText(const AFileName: string): string;
var
  F: TFileStream;
begin
  F := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    Result := '';
    SetLength(Result, F.Size);
    if Result <> '' then
      F.ReadBuffer(Result[1], Length(Result));
  finally
    F.Free;
  end;
end;

function StripComments(const S: string): string;
var
  A, B: SizeInt;
begin
  Result := S;
  A := Pos('<!--', Result);
  while A > 0 do
  begin
    B := PosEx('-->', Result, A + 4);
    if B = 0 then
      Break;
    Delete(Result, A, B + 3 - A);
    A := PosEx('<!--', Result, A);
  end;
end;

function EscapeHtml(const S: string): string;
begin
  Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
  Result := StringReplace(AdjustLineBreaks(Result, tlbsLF), #10, '<br>', [rfReplaceAll]);
end;

{ Finds the next tag from AFrom. AStart..AEnd-1 covers the braces too. }
function NextTag(const S: string; AFrom: SizeInt; out AStart, AEnd: SizeInt;
  out ATag: string): Boolean;
var
  P: SizeInt;
begin
  Result := False;
  AStart := PosEx('{{', S, AFrom);
  if AStart = 0 then
    Exit;
  P := PosEx('}}', S, AStart + 2);
  if P = 0 then
    raise Exception.Create('Template error: "{{" without "}}".');
  ATag := Trim(Copy(S, AStart + 2, P - AStart - 2));
  AEnd := P + 2;
  Result := True;
end;

function TagName(const ATag: string): string;
begin
  Result := ATag;
  if (Result <> '') and (Result[1] in ['#', '/']) then
    Result := Trim(Copy(Result, 2, MaxInt));
end;

{ Position of the closing tag matching list AName }
procedure FindClose(const S, AName: string; AFrom: SizeInt;
  out AStart, AEnd: SizeInt);
var
  Tag: string;
begin
  AEnd := AFrom;
  while NextTag(S, AEnd, AStart, AEnd, Tag) do
  begin
    if (Tag <> '') and (Tag[1] = '/') and (TagName(Tag) = AName) then
      Exit;
    if (Tag <> '') and (Tag[1] in ['#', '/']) then
      raise Exception.CreateFmt(
        'Template error: "{{%s}}" inside table "%s"; tables cannot be nested.',
        [Tag, AName]);
  end;
  raise Exception.CreateFmt('Template error: table "%s" is never closed.', [AName]);
end;

constructor TLabelTemplate.Create(const ABaseName: string);
begin
  inherited Create;
  FFields := TObjectList.Create(True);
  FYamlName := ExtractFileName(ABaseName) + '.yaml';
  if not FileExists(ABaseName + '.html') then
    raise Exception.CreateFmt('Template file not found: %s.html', [ABaseName]);
  try
    LoadFields(ABaseName + '.yaml', FFields);
  except
    on E: Exception do
      raise Exception.CreateFmt('Problem in %s: %s', [FYamlName, E.Message]);
  end;
  FHtml := StripComments(LoadText(ABaseName + '.html'));
  CheckTags;
end;

destructor TLabelTemplate.Destroy;
begin
  FFields.Free;
  inherited Destroy;
end;

function TLabelTemplate.GetField(AIndex: Integer): TField;
begin
  Result := TField(FFields[AIndex]);
end;

function TLabelTemplate.GetFieldCount: Integer;
begin
  Result := FFields.Count;
end;

function FindField(AList: TObjectList; const AName: string): TField;
var
  I: Integer;
begin
  for I := 0 to AList.Count - 1 do
    if TField(AList[I]).Name = AName then
      Exit(TField(AList[I]));
  Result := nil;
end;

{ Raises if the HTML does not match the field definitions }
procedure TLabelTemplate.CheckTags;

  function Lookup(const ATag: string; AType: TFieldType): TField;
  const
    Hints: array[TFieldType] of string = (
      'is a text field: write it as {{%0:s}}.',
      'is a table: write it as {{#%0:s}} ... {{/%0:s}}.');
  begin
    Result := FindField(FFields, TagName(ATag));
    if Result = nil then
      raise Exception.CreateFmt('The template uses {{%s}}, but %s has no field "%s".',
        [ATag, FYamlName, TagName(ATag)]);
    if Result.FieldType <> AType then
      raise Exception.CreateFmt('Template error: "%0:s" ' + Hints[Result.FieldType],
        [Result.Name]);
  end;

var
  A, B, CloseA, CloseB, P, Q: SizeInt;
  Tag, Inner: string;
  Table: TField;
begin
  B := 1;
  while NextTag(FHtml, B, A, B, Tag) do
  begin
    if (Tag <> '') and (Tag[1] = '/') then
      raise Exception.CreateFmt('Template error: "{{%s}}" closes nothing.', [Tag]);
    if (Tag = '') or (Tag[1] <> '#') then
    begin
      Lookup(Tag, ftText);
      Continue;
    end;
    Table := Lookup(Tag, ftTable);
    FindClose(FHtml, Table.Name, B, CloseA, CloseB);
    Inner := Copy(FHtml, B, CloseA - B);
    Q := 1;
    while NextTag(Inner, Q, P, Q, Tag) do
      if FindField(Table.Columns, TagName(Tag)) = nil then
        raise Exception.CreateFmt('The template uses {{%s}} inside table "%s", but ' +
          '%s has no such column.', [Tag, Table.Name, FYamlName]);
    B := CloseB;
  end;
end;

function TLabelTemplate.RenderPart(const S: string;
  AData: TJSONObject): string;
var
  From, A, B, CloseA, CloseB: SizeInt;
  Tag, Name, Inner: string;
  Rows: TJSONData;
  I: Integer;
begin
  Result := '';
  From := 1;
  while NextTag(S, From, A, B, Tag) do
  begin
    Result := Result + Copy(S, From, A - From);
    Name := TagName(Tag);
    if Tag[1] = '#' then
    begin
      FindClose(S, Name, B, CloseA, CloseB);
      Inner := Copy(S, B, CloseA - B);
      Rows := AData.Find(Name);
      if Rows is TJSONArray then
        for I := 0 to Rows.Count - 1 do
          Result := Result + RenderPart(Inner, Rows.Items[I] as TJSONObject);
      B := CloseB;
    end
    else
      Result := Result + EscapeHtml(AData.Get(Name, ''));
    From := B;
  end;
  Result := Result + Copy(S, From, MaxInt);
end;

function TLabelTemplate.Render(AData: TJSONObject): string;
begin
  Result := RenderPart(FHtml, AData);
end;

end.
