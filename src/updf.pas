unit uPdf;

{$mode objfpc}{$H+}

{ Turns HTML into a PDF whose pages have the label size (within 0.2 mm, as
  browsers round to whole pixels), by running a
  Chromium-based browser in headless mode. }

interface

uses
  Classes, SysUtils;

type
  TIdleProc = procedure of object;

{ Full path of the browser to use; raises if none is found }
function FindBrowser(const AConfigured: string): string;

{ Writes APdfFile and returns its page count. AWorkDir holds temporary files.
  ABaseDir resolves relative links such as images. }
function HtmlToPdf(const AHtml, ABaseDir, AWorkDir, ABrowser, APdfFile: string;
  AWidthMM, AHeightMM: Double; AIdle: TIdleProc): Integer;

implementation

uses
  Process, StrUtils, URIParser;

const
  TimeoutMS = 60000;

  { Sets page size and margin, then picks the largest text size that fits.
    Runs inside the page; %W and %H are the label size in mm. }
  PageScript =
    '<script>(function(){' +
    'var b=document.body,d=b.dataset,m=parseFloat(d.margin)||0,W=%W,H=%H;' +
    'var s=document.createElement("style");' +
    's.textContent="@page{size:"+W+"mm "+H+"mm;margin:"+m+"mm}"+' +
      '"body{width:"+(W-2*m)+"mm}";' +
    'document.head.appendChild(s);' +
    'var max=parseFloat(d.maxPt);if(!max)return;' +
    'var min=Math.min(parseFloat(d.minPt)||6,max),h=(H-2*m)*96/25.4-1;' +
    'function fits(p){b.style.fontSize=p+"pt";' +
      'return b.getBoundingClientRect().height<=h&&b.scrollWidth<=b.clientWidth;}' +
    'if(fits(max))return;' +
    'var lo=min,hi=max;' +
    'for(var i=0;i<12;i++){var p=(lo+hi)/2;if(fits(p))lo=p;else hi=p;}' +
    'fits(lo);' +
    '})();</script>';

  { Placed first in <head>, so that a template can override it }
  BaseStyle =
    '<style>*{box-sizing:border-box}' +
    'html,body{margin:0;padding:0;color:#000;background:#fff}' +
    'body{overflow-wrap:anywhere}</style>';

function FindBrowser(const AConfigured: string): string;
const
  Names: array[0..8] of string = ('google-chrome-stable', 'google-chrome',
    'chromium', 'chromium-browser', 'microsoft-edge-stable', 'microsoft-edge',
    'brave', 'brave-browser', 'chrome');
{$IFDEF WINDOWS}
  Places: array[0..3] of string = ('Google\Chrome\Application\chrome.exe',
    'Microsoft\Edge\Application\msedge.exe', 'Chromium\Application\chrome.exe',
    'BraveSoftware\Brave-Browser\Application\brave.exe');
  Roots: array[0..2] of string = ('ProgramFiles', 'ProgramFiles(x86)', 'LocalAppData');
{$ENDIF}
{$IFDEF DARWIN}
  Places: array[0..2] of string = (
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
    '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge');
{$ENDIF}
var
  S{$IFDEF WINDOWS}, R{$ENDIF}: string;
begin
  if AConfigured <> '' then
  begin
    if FileExists(AConfigured) then
      Exit(AConfigured);
    Result := ExeSearch(AConfigured, GetEnvironmentVariable('PATH'));
    if Result = '' then
      raise Exception.CreateFmt('The browser set in config.yaml was not found: %s',
        [AConfigured]);
    Exit;
  end;
{$IFDEF WINDOWS}
  for S in Places do
    for R in Roots do
    begin
      Result := IncludeTrailingPathDelimiter(GetEnvironmentVariable(R)) + S;
      if FileExists(Result) then
        Exit;
    end;
{$ENDIF}
{$IFDEF DARWIN}
  for S in Places do
    if FileExists(S) then
      Exit(S);
{$ENDIF}
  for S in Names do
  begin
    Result := ExeSearch(S{$IFDEF WINDOWS} + '.exe'{$ENDIF},
      GetEnvironmentVariable('PATH'));
    if Result <> '' then
      Exit;
  end;
  raise Exception.Create('No Chrome, Chromium, Edge or Brave browser was found. ' +
    'Install one, or set "browser:" in config.yaml.');
end;

function PreparePage(const AHtml, ABaseDir: string; AWidthMM, AHeightMM: Double): string;
var
  FS: TFormatSettings;
  Head, Script, Lower: string;
  P: SizeInt;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  Head := '<base href="' + FilenameToURI(IncludeTrailingPathDelimiter(ABaseDir)) +
    '">' + BaseStyle;
  Script := StringReplace(PageScript, '%W', FormatFloat('0.###', AWidthMM, FS), []);
  Script := StringReplace(Script, '%H', FormatFloat('0.###', AHeightMM, FS), []);

  Result := AHtml;
  Lower := LowerCase(Result);
  P := RPos('</body>', Lower);
  if P > 0 then
    Insert(Script, Result, P)
  else
    Result := Result + Script;
  P := Pos('<head>', Lower);
  if P > 0 then
    Insert(Head, Result, P + Length('<head>'))
  else
    Result := '<!DOCTYPE html><head><meta charset="utf-8">' + Head + '</head>' + Result;
end;

function CountPages(const AFileName: string): Integer;
const
  Mark = '/Type /Page';
var
  M: TMemoryStream;
  S: string;
  P: SizeInt;
begin
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(AFileName);
    SetString(S, PChar(M.Memory), M.Size);
  finally
    M.Free;
  end;
  Result := 0;
  P := Pos(Mark, S);
  while P > 0 do
  begin
    P := P + Length(Mark);
    if (P > Length(S)) or not (S[P] in ['A'..'Z', 'a'..'z']) then
      Inc(Result);
    P := PosEx(Mark, S, P);
  end;
end;

procedure RunBrowser(const ABrowser, AWorkDir, AHtmlFile, APdfFile: string;
  AIdle: TIdleProc);
var
  P: TProcess;
  Log, Chunk: string;
  Started: QWord;

  procedure Drain;
  var
    N: Integer;
  begin
    while P.Output.NumBytesAvailable > 0 do
    begin
      Chunk := '';
      SetLength(Chunk, P.Output.NumBytesAvailable);
      N := P.Output.Read(Chunk[1], Length(Chunk));
      Log := Log + Copy(Chunk, 1, N);
    end;
  end;

begin
  Log := '';
  P := TProcess.Create(nil);
  try
    P.Executable := ABrowser;
    P.Parameters.Add('--headless');
    P.Parameters.Add('--disable-gpu');
    P.Parameters.Add('--no-first-run');
    P.Parameters.Add('--disable-extensions');
    { own profile: never touches the user's, and works while a browser is open }
    P.Parameters.Add('--user-data-dir=' + AWorkDir + 'profile');
    P.Parameters.Add('--no-pdf-header-footer');
    P.Parameters.Add('--print-to-pdf=' + APdfFile);
    P.Parameters.Add(FilenameToURI(AHtmlFile));
    P.Options := [poUsePipes, poStderrToOutPut, poNoConsole];
    P.Execute;
    Started := GetTickCount64;
    while P.Running do
    begin
      Drain;
      if Assigned(AIdle) then
        AIdle();
      if GetTickCount64 - Started > TimeoutMS then
      begin
        P.Terminate(1);
        raise Exception.Create('The browser took too long to make the PDF.');
      end;
      Sleep(20);
    end;
    Drain;
  finally
    P.Free;
  end;
  if not FileExists(APdfFile) then
    raise Exception.Create('The browser did not make a PDF.' + LineEnding +
      RightStr(Trim(Log), 1000));
end;

procedure CopyTo(const ASource, ATarget: string);
var
  Src, Dst: TFileStream;
begin
  Src := TFileStream.Create(ASource, fmOpenRead or fmShareDenyNone);
  try
    Dst := TFileStream.Create(ATarget, fmCreate);
    try
      Dst.CopyFrom(Src, 0);
    finally
      Dst.Free;
    end;
  finally
    Src.Free;
  end;
end;

function HtmlToPdf(const AHtml, ABaseDir, AWorkDir, ABrowser, APdfFile: string;
  AWidthMM, AHeightMM: Double; AIdle: TIdleProc): Integer;
var
  WorkDir, HtmlFile, TempPdf, Page: string;
  F: TFileStream;
begin
  WorkDir := IncludeTrailingPathDelimiter(AWorkDir);
  HtmlFile := WorkDir + 'label.html';
  TempPdf := WorkDir + 'label.pdf';
  Page := PreparePage(AHtml, ABaseDir, AWidthMM, AHeightMM);
  F := TFileStream.Create(HtmlFile, fmCreate);
  try
    F.WriteBuffer(Page[1], Length(Page));
  finally
    F.Free;
  end;
  DeleteFile(TempPdf);
  RunBrowser(ABrowser, WorkDir, HtmlFile, TempPdf, AIdle);
  Result := CountPages(TempPdf);
  CopyTo(TempPdf, APdfFile);
end;

end.
