using System;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Collections.Generic;
using System.Diagnostics;
class Installer {
 static readonly Dictionary<string,string> Hashes=new Dictionary<string,string>(StringComparer.Ordinal){
 /* PAYLOAD_HASHES */
 };
 static string Digest(Stream s){using(var h=SHA256.Create())return BitConverter.ToString(h.ComputeHash(s)).Replace("-","").ToLowerInvariant();}
 static void Plain(string p){while(!String.IsNullOrEmpty(p)){if((File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0)throw new Exception("Unexpected link.");p=Path.GetDirectoryName(p);}}
 static bool Admin(){using(var id=WindowsIdentity.GetCurrent())return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);}
 static DirectorySecurity Security(){var a=new DirectorySecurity();a.SetSecurityDescriptorSddlForm("O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)");return a;}
 static void Validate(ZipArchive z){if(z.Entries.Count!=Hashes.Count)throw new Exception("Payload count.");var seen=new HashSet<string>(StringComparer.Ordinal);foreach(var e in z.Entries){string h;if(!Hashes.TryGetValue(e.FullName,out h)||!seen.Add(e.FullName))throw new Exception("Unexpected payload path.");using(var s=e.Open())if(Digest(s)!=h)throw new Exception("Payload hash.");}}
 static int Main(string[] args){string stage=null;bool pause=false;try{
  if(!Environment.Is64BitProcess)throw new Exception("Windows x64 required.");
  string mode=args.Length==0?"--install":args[0];if(args.Length>1||Array.IndexOf(new[]{"--verify","--install","--uninstall","--elevated-install","--elevated-uninstall"},mode)<0)throw new Exception("Invalid option.");
  using(var r=Assembly.GetExecutingAssembly().GetManifestResourceStream("BGM.Synthetic.Payload")){if(r==null)throw new Exception("Missing payload.");using(var z=new ZipArchive(r,ZipArchiveMode.Read,false)){Validate(z);if(mode=="--verify"){Console.WriteLine("PASS: exact synthetic-only payload hashes verified.");return 0;}
   if(!mode.StartsWith("--elevated-",StringComparison.Ordinal)){Console.WriteLine("BGM R17 isolated synthetic TEST only. No driver, capture or attendance. Existing V11.1 untouched.");var i=new ProcessStartInfo(Assembly.GetExecutingAssembly().Location,mode=="--uninstall"?"--elevated-uninstall":"--elevated-install"){UseShellExecute=true,Verb="runas"};using(var p=Process.Start(i)){p.WaitForExit();return p.ExitCode;}}
   pause=true;if(!Admin()||Process.GetCurrentProcess().SessionId==0)throw new Exception("Interactive Administrator required.");
   string parent=Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);Plain(parent);stage=Path.Combine(parent,"BGM-R17-SYNTHETIC-STAGE-"+Guid.NewGuid().ToString("N"));if(Directory.Exists(stage))throw new Exception("Stage already exists.");Directory.CreateDirectory(stage,Security());
   foreach(var e in z.Entries){string path=Path.Combine(stage,e.FullName.Replace('/','\\'));Directory.CreateDirectory(Path.GetDirectoryName(path));using(var input=e.Open())using(var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None))input.CopyTo(output);using(var f=File.OpenRead(path))if(Digest(f)!=Hashes[e.FullName])throw new Exception("Extracted file hash.");}
   string ps=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"System32","WindowsPowerShell","v1.0","powershell.exe");Plain(ps);var si=new ProcessStartInfo(ps,"-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File \""+Path.Combine(stage,"Setup.ps1")+"\""+(mode=="--elevated-uninstall"?" -Uninstall":"")){UseShellExecute=false,WorkingDirectory=stage};using(var p=Process.Start(si)){p.WaitForExit();Console.WriteLine("Setup exit code: "+p.ExitCode);return p.ExitCode;}
  }}
 }catch(Exception e){Console.Error.WriteLine("Synthetic installer failed: "+e.GetType().Name);return 1;}finally{if(stage!=null&&Directory.Exists(stage)){try{Plain(stage);Directory.Delete(stage,true);}catch{Console.Error.WriteLine("Stage cleanup not confirmed; administrator review required.");}}if(pause){Console.WriteLine("Press Enter to close.");Console.ReadLine();}}}
}
