using System;
using System.IO;
using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading.Tasks;
using System.Text;
using System.Runtime.InteropServices;
public static class BgmR17IsolatedPipe {
  public const string Name="BGM-HU20-R17-ISOLATED-TEST-v1";
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetNamedPipeClientSessionId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe, out uint session);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetNamedPipeServerSessionId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe, out uint session);
  public static bool IsService(NamedPipeClientStream p) { uint n; return GetNamedPipeServerSessionId(p.SafePipeHandle,out n) && n==0 && p.GetAccessControl().GetOwner(typeof(SecurityIdentifier)).Value=="S-1-5-19"; }
  public static NamedPipeServerStream Server() {
    var s=new PipeSecurity(); s.SetAccessRuleProtection(true,false); s.SetOwner(new SecurityIdentifier("S-1-5-19"));
    s.AddAccessRule(new PipeAccessRule(new SecurityIdentifier("S-1-5-2"),PipeAccessRights.FullControl,AccessControlType.Deny));
    foreach(var sid in new[]{"S-1-5-18","S-1-5-19","S-1-5-32-544"}) s.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(sid),PipeAccessRights.FullControl,AccessControlType.Allow));
    s.AddAccessRule(new PipeAccessRule(new SecurityIdentifier("S-1-5-4"),PipeAccessRights.ReadWrite|PipeAccessRights.Synchronize|PipeAccessRights.ReadPermissions,AccessControlType.Allow));
    return new NamedPipeServerStream(Name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous,4096,16384,s);
  }
  public static bool Interactive(NamedPipeServerStream p) { uint n; return GetNamedPipeClientSessionId(p.SafePipeHandle,out n) && n!=0; }
  public static async Task<byte[]> ReadExact(Stream p,int n) { var b=new byte[n]; int k=0; while(k<n) { int r=await p.ReadAsync(b,k,n-k).ConfigureAwait(false); if(r==0) throw new EndOfStreamException(); k+=r; } return b; }
  public static async Task<string> ReadFrame(Stream p) { var head=await ReadExact(p,4).ConfigureAwait(false); int n=BitConverter.ToInt32(head,0); if(n<1||n>16384) throw new InvalidDataException(); var b=await ReadExact(p,n).ConfigureAwait(false); return new UTF8Encoding(false,true).GetString(b); }
  public static void WriteFrame(Stream p,string value) { var b=new UTF8Encoding(false,true).GetBytes(value); if(b.Length<1||b.Length>16384) throw new InvalidDataException(); var data=new byte[b.Length+4]; Buffer.BlockCopy(BitConverter.GetBytes(b.Length),0,data,0,4); Buffer.BlockCopy(b,0,data,4,b.Length); var w=p.WriteAsync(data,0,data.Length); if(!w.Wait(1500)) { p.Dispose(); throw new IOException("Pipe write timed out"); } w.GetAwaiter().GetResult(); }
  public static Task<int> WatchClose(Stream p) { return p.ReadAsync(new byte[1],0,1); }
}
