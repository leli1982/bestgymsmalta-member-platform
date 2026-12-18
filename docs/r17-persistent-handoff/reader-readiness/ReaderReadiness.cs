// R17 isolated reader-startup diagnostic. NO fingerprint capture, template, match,
// enrollment, network, attendance, credential or production code. Do not install as service.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;

internal static class ReaderReadiness {
    const string Prefix="BGM-HU20-R17-READER-READINESS-";
    const int Integrity=20, Identity=21, InitFailed=22, OpenFailed=23, CloseFailed=24, SdkException=25;
    const uint LOAD_LIBRARY_SEARCH_USER_DIRS=0x400, LOAD_LIBRARY_SEARCH_SYSTEM32=0x800;
    static readonly Dictionary<string,string> Pins=new Dictionary<string,string>(StringComparer.Ordinal) {
      {"SecuGen.FDxSDKPro.Windows.dll","8b0b4874096e45ddab04e51f89b47a00ba8541ce61bd910e8f41e04cc9fff172"},
      {"sgfpamx.dll","5536fe0b0b3ccaf53733d9a2f5409cd5868a5a5daaf03b8c00862df4f2926115"},
      {"sgfplib.dll","8f06d5a827facd202e8140ed9fbe892ba6816a8507f17055a7c83be21f403cfa"},
      {"sgwsqlib.dll","25695e7e71cd1b013338f4fbbe7bb51d8887a323977b68ef259bbea48289db7f"}
    };
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetDefaultDllDirectories(uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr AddDllDirectory(string path);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool RemoveDllDirectory(IntPtr cookie);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool inJob);
    static string Exe {get {return Assembly.GetExecutingAssembly().Location;}}
    static string ProgramFiles {get {return Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);}}
    static bool IsAdmin() {using(var id=WindowsIdentity.GetCurrent()) return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);}
    static void Plain(string p) {
      while(!String.IsNullOrEmpty(p)) {if((File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0) throw new IOException("Link rejected");p=Path.GetDirectoryName(p);}
    }
    static bool ProtectedContext(out string root) {
      root=Path.GetDirectoryName(Exe);
      if(!Environment.Is64BitProcess || Process.GetCurrentProcess().SessionId!=0) return false;
      using(var id=WindowsIdentity.GetCurrent()) if(id.User.Value!="S-1-5-19") return false;
      string suffix=Path.GetFileName(root);Guid unique;
      if(!String.Equals(Path.GetDirectoryName(root),ProgramFiles,StringComparison.OrdinalIgnoreCase) ||
         !suffix.StartsWith(Prefix,StringComparison.Ordinal) || !Guid.TryParseExact(suffix.Substring(Prefix.Length),"N",out unique) ||
         !String.Equals(Path.GetFileName(Exe),"BGM-R17-Reader-Readiness-TEST.exe",StringComparison.Ordinal)) return false;
      try{Plain(root);Plain(Exe);Plain(Path.Combine(root,"State"));return Directory.Exists(Path.Combine(root,"State"));}catch{return false;}
    }
    static string Hash(string path) {using(var f=File.OpenRead(path))using(var h=SHA256.Create())return BitConverter.ToString(h.ComputeHash(f)).Replace("-","").ToLowerInvariant();}
    static string VerifySdk() {
      string dir=Path.Combine(ProgramFiles,"BGM-HU20-ISOLATED-TEST","SDK");
      Plain(dir);
      foreach(var p in Pins){string f=Path.Combine(dir,p.Key);Plain(f);if(!String.Equals(Hash(f),p.Value,StringComparison.Ordinal))throw new IOException("SDK integrity");}
      return dir;
    }
    static int Call(object manager,string method,params object[] args) {
      // Only the three fixed startup/cleanup functions are reachable. No capture API is named.
      if(method!="Init" && method!="OpenDevice" && method!="CloseDevice") throw new InvalidOperationException("Unsupported diagnostic call");
      object value=manager.GetType().InvokeMember(method,BindingFlags.Public|BindingFlags.Instance|BindingFlags.InvokeMethod,null,manager,args,System.Globalization.CultureInfo.InvariantCulture);
      return Convert.ToInt32(value,System.Globalization.CultureInfo.InvariantCulture);
    }
    static int OpenCloseOnly() {
      string root;bool inJob;
      if(!ProtectedContext(out root) || !IsProcessInJob(Process.GetCurrentProcess().Handle,IntPtr.Zero,out inJob) || !inJob) return Identity;
      string sdk;try{sdk=VerifySdk();}catch{return Integrity;}
      object manager=null;bool opened=false;IntPtr dllDir=IntPtr.Zero;int status=SdkException;
      try {
        // Restrict native resolution to the verified SDK directory and Windows System32.
        if(!SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32|LOAD_LIBRARY_SEARCH_USER_DIRS)) return Integrity;
        dllDir=AddDllDirectory(sdk);if(dllDir==IntPtr.Zero)return Integrity;
        string managed=Path.Combine(sdk,"SecuGen.FDxSDKPro.Windows.dll");
        Assembly a=Assembly.LoadFrom(managed);
        if(!String.Equals(a.Location,managed,StringComparison.OrdinalIgnoreCase))return Integrity;
        Type managerType=a.GetType("SecuGen.FDxSDKPro.Windows.SGFingerPrintManager",true);
        Type deviceType=a.GetType("SecuGen.FDxSDKPro.Windows.SGFPMDeviceName",true);
        manager=Activator.CreateInstance(managerType);
        if(Call(manager,"Init",Enum.Parse(deviceType,"DEV_AUTO",false))!=0)status=InitFailed;
        else if(Call(manager,"OpenDevice",0x255)!=0)status=OpenFailed;
        else{opened=true;status=0;}
      }catch{status=SdkException;}
      finally {
        if(opened && manager!=null){try{if(Call(manager,"CloseDevice")!=0)status=CloseFailed;}catch{status=CloseFailed;}}
        if(manager is IDisposable){try{((IDisposable)manager).Dispose();}catch{status=CloseFailed;}}
        if(dllDir!=IntPtr.Zero && !RemoveDllDirectory(dllDir))status=CloseFailed;
      }
      return status;
    }
    static string Status(ReadinessSupervisor.Result r) {
      if(r.ActiveAfter!=0)return "CONTAINMENT_UNCONFIRMED";
      if(r.Outcome=="deadline")return "READER_TIMEOUT";
      if(r.Outcome=="cancelled")return "CANCELLED";
      if(r.Outcome=="descendant")return "CONTAINMENT_UNCONFIRMED";
      if(r.Outcome=="completed" && r.ExitCode==0)return "OPEN_CLOSE_CONFIRMED";
      if(r.Outcome!="failed")return "READINESS_UNCONFIRMED";
      switch(r.ExitCode){case Integrity:return "SDK_INTEGRITY_REJECTED";case Identity:return "PROTECTED_IDENTITY_REJECTED";case InitFailed:return "READER_INIT_FAILED";case OpenFailed:return "READER_OPEN_FAILED";case CloseFailed:return "READER_CLOSE_FAILED";default:return "SDK_STARTUP_UNCONFIRMED";}
    }
    static int ProtectedRun() {
      string root;if(!ProtectedContext(out root))return Identity;
      string report=Path.Combine(root,"State","result.txt"), tmp=Path.Combine(root,"State","result.tmp");
      if(File.Exists(report) || File.Exists(tmp))return Identity; // one run only
      string result="CONTAINMENT_UNCONFIRMED";
      try{result=Status(ReadinessSupervisor.Run("reader",20000,CancellationToken.None));}catch{}
      try {
        using(var f=new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
          byte[] bytes=new UTF8Encoding(false).GetBytes("RESULT: "+result+"\r\nPHYSICAL_CAPTURE: false\r\nATTENDANCE_RECORDED: false\r\n");f.Write(bytes,0,bytes.Length);f.Flush(true);
        }
        File.Move(tmp,report);
      }catch{return 27;}
      return result=="OPEN_CLOSE_CONFIRMED" ? 0 : 1;
    }
    static int AdminRun() {
      if(!Environment.Is64BitProcess || !IsAdmin() || Process.GetCurrentProcess().SessionId==0)return Identity;
      // Embedded orchestration is exact source. Only path input is own executable, encoded as data.
      string script;using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("BGM.ReaderReadiness.Setup"))using(var r=new StreamReader(stream,Encoding.UTF8))script=r.ReadToEnd();
      string encodedExe=Convert.ToBase64String(Encoding.UTF8.GetBytes(Exe));
      script="$source=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+encodedExe+"'))\r\n"+script;
      string ps=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"System32","WindowsPowerShell","v1.0","powershell.exe");Plain(ps);
      var info=new ProcessStartInfo(ps,"-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -EncodedCommand "+Convert.ToBase64String(Encoding.Unicode.GetBytes(script))){UseShellExecute=false};
      using(var p=Process.Start(info)){p.WaitForExit();return p.ExitCode;}
    }
    static void Require(string name,bool ok){if(!ok)throw new Exception("FAIL: "+name);Console.WriteLine("PASS: "+name);}
    static int SelfTest() {
      // No SDK or reader access in CI. Exercise actual supervisor and result classification.
      Require("successful child classification",Status(ReadinessSupervisor.Run("return",5000,CancellationToken.None))=="OPEN_CLOSE_CONFIRMED");
      Require("unavailable child classification",Status(ReadinessSupervisor.Run("unavailable",5000,CancellationToken.None))=="READER_OPEN_FAILED");
      Require("hung child classified as timeout",Status(ReadinessSupervisor.Run("hang",1000,CancellationToken.None))=="READER_TIMEOUT");
      Require("cleanup uncertainty never passes",Status(new ReadinessSupervisor.Result{Outcome="completed",ExitCode=0,ActiveAfter=1})=="CONTAINMENT_UNCONFIRMED");
      Require("wrong service identity rejected before SDK access",OpenCloseOnly()==Identity);
      Require("unrecognized status fails closed",Status(new ReadinessSupervisor.Result{Outcome="failed",ExitCode=99,ActiveAfter=0})=="SDK_STARTUP_UNCONFIRMED");
      Require("SDK hash mismatch fails closed",Status(new ReadinessSupervisor.Result{Outcome="failed",ExitCode=Integrity,ActiveAfter=0})=="SDK_INTEGRITY_REJECTED");
      Require("SDK close failure never passes",Status(new ReadinessSupervisor.Result{Outcome="failed",ExitCode=CloseFailed,ActiveAfter=0})=="READER_CLOSE_FAILED");
      return 0;
    }
    static int Main(string[] args) {
      try {
        if(args.Length>1)return 2;
        string mode=args.Length==0?"--check":args[0];
        switch(mode){
          case "--selftest":return SelfTest();
          case "--fixture-return":return 0;
          case "--fixture-unavailable":return OpenFailed;
          case "--fixture-hang":Thread.Sleep(Timeout.Infinite);return 3;
          case "--reader-child":return OpenCloseOnly();
          case "--run-protected":return ProtectedRun();
          case "--check":
            Console.WriteLine("BGM R17 READINESS CHECK - NO FINGERPRINT CAPTURE OR ATTENDANCE.\nOnly run after BGM authorizes the isolated reader-startup check. Close any existing kiosk.\nType START to authorize this local open/close diagnostic, or close the window.");
            if(Console.ReadLine()!="START")return 2;
            using(var p=Process.Start(new ProcessStartInfo(Exe,"--elevated"){UseShellExecute=true,Verb="runas"})){p.WaitForExit();return p.ExitCode;}
          case "--elevated":int code=AdminRun();Console.WriteLine("Diagnostic exit code: "+code+". Press Enter to close.");Console.ReadLine();return code;
          default:return 2;
        }
      }catch{Console.Error.WriteLine("READINESS DIAGNOSTIC NOT CONFIRMED. No automatic retry.");return 1;}
    }
}
