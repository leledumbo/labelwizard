unit uYaml;

{$mode objfpc}{$H+}

{ Helpers for reading YAML files.

  The YAML tree is read directly: converting it to JSON first would turn a
  value like "0812" into a number and lose the zero. }

interface

uses
  SysUtils, fpyaml.data;

type
  { A file with "name: ..." entries at the top level }
  TYamlFile = class
  private
    FStream: TYAMLStream;
    FRoot: TYAMLMapping;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    { nil if there is no such entry }
    function Section(const AName: string): TYAMLData;
    { nil if the file has no entries }
    property Root: TYAMLMapping read FRoot;
  end;

function IsEmpty(AData: TYAMLData): Boolean;
function KeyOf(AMap: TYAMLMapping; AIndex: Integer): string;
{ AWhat names the value in error messages }
function TextOf(AData: TYAMLData; const AWhat: string): string;

implementation

uses
  fpyaml.parser;

constructor TYamlFile.Create(const AFileName: string);
var
  Parser: TYAMLParser;
  Data: TYAMLData;
begin
  inherited Create;
  if not FileExists(AFileName) then
    raise Exception.CreateFmt('File not found: %s', [AFileName]);
  Parser := TYAMLParser.Create(AFileName);
  try
    FStream := Parser.Parse;
  finally
    Parser.Free;
  end;
  if (FStream.DocumentCount = 0) or (FStream.Documents[0].Count = 0) then
    Exit;
  Data := FStream.Documents[0][0];
  if IsEmpty(Data) then
    Exit;
  if not (Data is TYAMLMapping) or (FStream.DocumentCount > 1)
    or (FStream.Documents[0].Count > 1) then
    raise Exception.Create('The file must consist of names, each followed by a colon.');
  FRoot := TYAMLMapping(Data);
end;

destructor TYamlFile.Destroy;
begin
  FStream.Free;
  inherited Destroy;
end;

function TYamlFile.Section(const AName: string): TYAMLData;
var
  I: Integer;
begin
  if FRoot <> nil then
    for I := 0 to FRoot.Count - 1 do
      if KeyOf(FRoot, I) = AName then
        Exit(FRoot[I]);
  Result := nil;
end;

function IsEmpty(AData: TYAMLData): Boolean;
begin
  Result := (AData = nil) or ((AData is TYAMLScalar) and (Trim(AData.AsString) = ''));
end;

function KeyOf(AMap: TYAMLMapping; AIndex: Integer): string;
begin
  if not (AMap.Key[AIndex] is TYAMLScalar) then
    raise Exception.Create('Names must be plain text.');
  Result := Trim(AMap.Key[AIndex].AsString);
end;

function TextOf(AData: TYAMLData; const AWhat: string): string;
begin
  if AData = nil then
    Exit('');
  if not (AData is TYAMLScalar) then
    raise Exception.CreateFmt('%s must be a single value.', [AWhat]);
  Result := Trim(AData.AsString);
end;

end.
