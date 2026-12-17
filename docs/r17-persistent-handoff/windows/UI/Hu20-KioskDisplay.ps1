#Requires -Version 5.1
# Candidate native presentation layer. No network, disk cache, scanner or attendance writes.
function Initialize-Hu20KioskDisplay {
  if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) { throw 'HU20 TEST requires Windows PowerShell -STA.' }
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  if (-not ('BgmHu20CandidateScreen' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Windows.Forms;
using System.IO;
public sealed class BgmHu20CandidateScreen : Form {
    readonly Color yellow=Color.FromArgb(255,180,0), muted=Color.FromArgb(161,161,170), panel=Color.FromArgb(23,23,23), green=Color.FromArgb(110,231,183), red=Color.FromArgb(248,113,113);
    public string State="connecting", Person="", StaffNo="", PunchTime="", PunchDate="", Gym="", TerminalGym="";
    public bool Pilot=false, Preview=false;
    public int Seconds=5;
    Bitmap portrait;
    public BgmHu20CandidateScreen() {
      Text="BestGymsMalta | HU20 TEST"; BackColor=Color.FromArgb(9,9,9);
      FormBorderStyle=FormBorderStyle.None; WindowState=FormWindowState.Maximized; StartPosition=FormStartPosition.CenterScreen;
      KeyPreview=true; TopMost=true; ShowInTaskbar=true; DoubleBuffered=true;
      KeyDown += delegate(object sender, KeyEventArgs e) { if(e.KeyCode==Keys.Escape) { e.SuppressKeyPress=true; Close(); } };
    }
    public void ClearPortrait() { if(portrait!=null) { portrait.Dispose(); portrait=null; } }
    public void SetPortrait(string value) {
      ClearPortrait();
      if(String.IsNullOrEmpty(value) || value.Length>1400000) return;
      try { using(MemoryStream ms=new MemoryStream(Convert.FromBase64String(value))) using(Image img=Image.FromStream(ms,true,true)) {
        if(img.Width>2048 || img.Height>2048 || img.Width<1 || img.Height<1) return;
        portrait=new Bitmap(img);
      }} catch { ClearPortrait(); }
    }
    protected override void Dispose(bool disposing) { if(disposing) ClearPortrait(); base.Dispose(disposing); }
    static GraphicsPath Round(RectangleF r,float radius) { GraphicsPath p=new GraphicsPath(); float d=radius*2; p.AddArc(r.Left,r.Top,d,d,180,90); p.AddArc(r.Right-d,r.Top,d,d,270,90); p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90); p.AddArc(r.Left,r.Bottom-d,d,d,90,90); p.CloseFigure(); return p; }
    static void FillRound(Graphics g,RectangleF r,float radius,Color c) { using(GraphicsPath p=Round(r,radius)) using(Brush b=new SolidBrush(c)) g.FillPath(b,p); }
    static void BorderRound(Graphics g,RectangleF r,float radius,Color c,float width) { using(GraphicsPath p=Round(r,radius)) using(Pen pen=new Pen(c,width)) g.DrawPath(pen,p); }
    static void Label(Graphics g,string value,float size,Color c,RectangleF rect,bool bold) { using(Font f=new Font("Segoe UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel)) using(Brush b=new SolidBrush(c)) using(StringFormat sf=new StringFormat()) { sf.Alignment=StringAlignment.Center; sf.LineAlignment=StringAlignment.Center; sf.Trimming=StringTrimming.EllipsisCharacter; sf.FormatFlags=StringFormatFlags.NoWrap; g.DrawString(value??"",f,b,rect,sf); } }
    void DrawPortrait(Graphics g,RectangleF r) {
      using(Brush b=new SolidBrush(Color.FromArgb(48,48,48))) g.FillEllipse(b,r);
      if(portrait!=null) { GraphicsState saved=g.Save(); using(GraphicsPath path=new GraphicsPath()) { path.AddEllipse(r); g.SetClip(path); float s=Math.Max(r.Width/portrait.Width,r.Height/portrait.Height); float w=portrait.Width*s,h=portrait.Height*s; g.DrawImage(portrait,r.X+(r.Width-w)/2,r.Y+(r.Height-h)/2,w,h); } g.Restore(saved); }
      else { using(Pen p=new Pen(yellow,5)) { p.StartCap=LineCap.Round; p.EndCap=LineCap.Round; g.DrawEllipse(p,r.X+62,r.Y+32,48,48); g.DrawArc(p,r.X+41,r.Y+88,90,64,180,180); } }
      using(Pen p=new Pen(yellow,4)) g.DrawEllipse(p,r);
    }
    void Finger(Graphics g,float x,float y) { using(Pen p=new Pen(yellow,4)) { p.StartCap=LineCap.Round;p.EndCap=LineCap.Round; for(int i=0;i<5;i++){float d=88-i*14; g.DrawArc(p,x+(88-d)/2,y+(88-d)/2,d,d,170,235);} g.DrawLine(p,x+44,y+44,x+44,y+75); } }
    protected override void OnPaint(PaintEventArgs e) {
      base.OnPaint(e); Graphics g=e.Graphics; g.SmoothingMode=SmoothingMode.AntiAlias; g.InterpolationMode=InterpolationMode.HighQualityBicubic; g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
      float s=Math.Min(ClientSize.Width/900f,ClientSize.Height/680f); if(s<=0) return; g.TranslateTransform((ClientSize.Width-900*s)/2,(ClientSize.Height-680*s)/2); g.ScaleTransform(s,s);
      Label(g,"BESTGYMSMALTA",17,yellow,new RectangleF(60,12,780,30),true); Label(g,"Staff Attendance",30,Color.White,new RectangleF(60,40,780,43),true);
      FillRound(g,new RectangleF(60,95,780,525),32,panel); BorderRound(g,new RectangleF(60,95,780,525),32,Color.FromArgb(56,56,56),1);
      bool success=State=="clock_in"||State=="clock_out";
      if(success) {
        DrawPortrait(g,new RectangleF(362,116,176,176)); Label(g,Person,34,Color.White,new RectangleF(90,302,720,47),true);
        Label(g,String.IsNullOrEmpty(StaffNo)?"Staff No. not available":"Staff No. "+StaffNo,17,muted,new RectangleF(90,350,720,26),false);
        FillRound(g,new RectangleF(252,389,396,64),16,Color.FromArgb(18,55,43)); BorderRound(g,new RectangleF(252,389,396,64),16,Color.FromArgb(50,130,100),1);
        using(Pen p=new Pen(green,3)){g.DrawEllipse(p,278,410,22,22);g.DrawLines(p,new PointF[]{new PointF(283,421),new PointF(288,426),new PointF(296,416)});}
        Label(g,State=="clock_in"?"CLOCKED IN":"CLOCKED OUT",30,green,new RectangleF(305,389,320,64),true);
        Label(g,String.IsNullOrEmpty(PunchTime)?"Time unavailable":PunchTime,42,yellow,new RectangleF(90,461,720,59),true);
        string where=String.IsNullOrEmpty(Gym)?TerminalGym:Gym; string details=String.IsNullOrEmpty(PunchDate)?where:PunchDate+"  \u00b7  "+where;
        Label(g,details,19,Color.FromArgb(212,212,216),new RectangleF(85,521,730,31),false);
        Label(g,"Returning to standby in "+Seconds+"s",16,muted,new RectangleF(90,568,720,29),false);
      } else {
        string title="CONNECTING",desc="Checking TEST kiosk approval"; Color accent=yellow;
        switch(State){case "handoff_pass":title="HANDOFF VERIFIED";desc="Synthetic TEST only. No attendance recorded.";accent=green;break;case "ready": title="PLACE FINGER";desc="Place your enrolled finger on the reader to clock in or out.";break;case "reading":title="READING";desc="Keep your finger on the scanner";break;case "remove":title="REMOVE FINGER";desc="Lift your finger from the sensor";break;case "verifying":title="VERIFYING";desc="Confirming central TEST recognition";break;case "duplicate":title="ALREADY SCANNED";desc="No change made. Your previous punch is recorded.";accent=yellow;break;case "cooldown":title="PLEASE WAIT";desc="Preparing next permitted scan";accent=muted;break;case "recovering":title="RECONNECTING";desc="Keep the reader clear. Preparing a safe scan.";break;case "rejected":title="FINGERPRINT NOT RECOGNISED";desc="No attendance recorded. Please try again.";accent=red;break;case "finished":title="TEST ENDED";desc="Window expired, stopped or scan budget used";accent=muted;break;case "reader_error":title="READER UNAVAILABLE";desc="Waiting for reader connection. Scanning paused.";accent=yellow;break;case "network_error":title="NETWORK UNAVAILABLE";desc="Waiting for internet connection. Scanning paused.";accent=yellow;break;case "uncertain":title="CHECK ATTENDANCE";desc="Result uncertain. Ask Super Admin before rescanning";accent=red;break;case "error":title="OUT OF SERVICE";desc="Automatic TEST scanning stopped";accent=red;break;}
        using(Brush b=new SolidBrush(Color.FromArgb(45,accent))) g.FillEllipse(b,378,170,144,144); using(Pen p=new Pen(Color.FromArgb(100,accent),1))g.DrawEllipse(p,378,170,144,144);
        if(accent==red){Label(g,"!",82,red,new RectangleF(378,170,144,144),true);}else Finger(g,406,198);
        Label(g,State=="ready"?"TERMINAL READY":"TEST TERMINAL",16,accent,new RectangleF(90,337,720,30),true);
        Label(g,title,title.Length>22?34:48,Color.White,new RectangleF(75,374,750,70),true);
        Label(g,desc,20,muted,new RectangleF(76,459,748,45),false);
        Label(g,TerminalGym,18,muted,new RectangleF(90,535,720,36),false);
      }
      string footer=Preview?"OFFLINE DESIGN PREVIEW  |  Fictional data only  |  ESC closes":(Pilot?"STAFF PILOT TEST  |  NOT PRODUCTION  |  ESC closes the scanner":"HU20 TEST  |  No real employee punches  |  ESC closes the scanner");
      Label(g,footer,16,muted,new RectangleF(40,632,820,34),false);
    }
}
'@
  }
  [System.Windows.Forms.Application]::EnableVisualStyles()
  $script:Hu20DisplayClosed = $false
  $script:Hu20RealStaffPilot = $false
  $script:Hu20Display = New-Object BgmHu20CandidateScreen
  $script:Hu20Display.Add_FormClosed({ $script:Hu20DisplayClosed = $true })
  $script:Hu20Display.Show()
  Assert-Hu20KioskDisplay
}
function Assert-Hu20KioskDisplay {
  if ($null -eq $script:Hu20Display -or $script:Hu20DisplayClosed -or $script:Hu20Display.IsDisposed) { throw 'KIOSK_DISPLAY_CLOSED: automatic TEST scanning stopped safely.' }
  [System.Windows.Forms.Application]::DoEvents()
  if ($script:Hu20DisplayClosed -or $script:Hu20Display.IsDisposed) { throw 'KIOSK_DISPLAY_CLOSED: automatic TEST scanning stopped safely.' }
}
function Set-Hu20KioskMode { param([Parameter(Mandatory=$true)][bool]$Enabled) Assert-Hu20KioskDisplay; $script:Hu20RealStaffPilot=$Enabled; $script:Hu20Display.Pilot=$Enabled; $script:Hu20Display.Refresh() }
function Set-Hu20KioskLocation { param([Parameter(Mandatory=$true)][string]$GymName) Assert-Hu20KioskDisplay; $safe=($GymName -replace '[\r\n\t]',' ').Trim(); if(-not $safe){throw 'Registered TEST gym name is empty.'}; $script:Hu20Display.TerminalGym=$safe.Substring(0,[Math]::Min(80,$safe.Length)); $script:Hu20Display.Refresh(); Assert-Hu20KioskDisplay }
function Show-Hu20KioskStatus {
  param([ValidateSet('connecting','ready','reading','remove','verifying','clock_in','clock_out','duplicate','cooldown','recovering','rejected','finished','reader_error','network_error','uncertain','error','handoff_pass')][string]$State,[string]$Person='', [string]$StaffNo='', [string]$PunchTime='', [string]$PunchDate='', [string]$Gym='', [string]$PortraitBase64='')
  Assert-Hu20KioskDisplay
  $d=$script:Hu20Display
  if ($State -in @('recovering','reader_error','network_error') -and $d.State -ceq $State) { return }
  $d.ClearPortrait(); $d.Person=''; $d.StaffNo=''; $d.PunchTime=''; $d.PunchDate=''; $d.Gym=''; $d.State=$State; $d.Seconds=5
  if($State -in @('clock_in','clock_out')) { $d.Person=$Person; $d.StaffNo=$StaffNo; $d.PunchTime=$PunchTime; $d.PunchDate=$PunchDate; $d.Gym=$Gym; $d.SetPortrait($PortraitBase64) }
  $d.Refresh(); Assert-Hu20KioskDisplay
}
function Wait-Hu20KioskUi([int]$Milliseconds) {
  $watch=[System.Diagnostics.Stopwatch]::StartNew()
  while($watch.ElapsedMilliseconds -lt $Milliseconds) {
    Assert-Hu20KioskDisplay
    if($script:Hu20Display.State -in @('clock_in','clock_out')) { $left=[int][Math]::Ceiling(($Milliseconds-$watch.ElapsedMilliseconds)/1000.0); if($left -ne $script:Hu20Display.Seconds){$script:Hu20Display.Seconds=$left; $script:Hu20Display.Refresh()} }
    Start-Sleep -Milliseconds 50
  }
  Assert-Hu20KioskDisplay
  if ($script:Hu20Display.State -in @('clock_in','clock_out')) { Show-Hu20KioskStatus -State ready }
}
function Close-Hu20KioskDisplay {
  if($null -ne $script:Hu20Display) { if(-not $script:Hu20Display.IsDisposed){$script:Hu20Display.ClearPortrait(); $script:Hu20Display.Close()}; $script:Hu20Display.Dispose() }
  $script:Hu20DisplayClosed=$true; $script:Hu20Display=$null
}

# Consume only optional metadata attached to an already-confirmed TEST punch.
# No network requests or attendance decisions are made in this function.
function Get-Hu20DisplayValue($Object, [string]$Name, [int]$MaxLength) {
  if ($null -eq $Object) { return '' }
  $property = $Object.PSObject.Properties[$Name]
  if ($null -eq $property -or $property.Value -isnot [string]) { return '' }
  $value = $property.Value
  if ($value.Length -gt $MaxLength) { return '' }
  return $value
}
function Show-Hu20ConfirmedPunch {
  param([ValidateSet('clock_in','clock_out')][string]$State, [string]$MatchedName, $Response)
  $metadata = $null
  $prop = $Response.PSObject.Properties['display']
  if ($null -ne $prop) { $metadata = $prop.Value }
  $name = Get-Hu20DisplayValue $metadata 'name' 100
  if ([string]::IsNullOrWhiteSpace($name)) { $name = $MatchedName }
  $gym = Get-Hu20DisplayValue $metadata 'gymName' 80
  $staffNo = Get-Hu20DisplayValue $metadata 'staffNumber' 50
  $photo = Get-Hu20DisplayValue $metadata 'photoBase64' 1400000
  $rawStamp = Get-Hu20DisplayValue $metadata 'recordedAt' 64
  $date = ''; $time = ''
  if ($rawStamp -match '(Z|[+-]\d{2}:\d{2})$') {
    try {
      $stamp = [DateTimeOffset]::Parse($rawStamp, [Globalization.CultureInfo]::InvariantCulture)
      $zone = [TimeZoneInfo]::FindSystemTimeZoneById('W. Europe Standard Time')
      $local = [TimeZoneInfo]::ConvertTime($stamp, $zone)
      $date = $local.ToString('dd/MM/yyyy', [Globalization.CultureInfo]::InvariantCulture)
      $time = $local.ToString('HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
    } catch { $date = ''; $time = '' }
  }
  Show-Hu20KioskStatus -State $State -Person $name -StaffNo $staffNo -PunchDate $date -PunchTime $time -Gym $gym -PortraitBase64 $photo
}
