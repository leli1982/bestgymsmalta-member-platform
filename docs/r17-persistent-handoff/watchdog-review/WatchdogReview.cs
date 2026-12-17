// R17 native-call containment review. Fixed generated fixtures ONLY. No reader, SDK,
// credentials, roster, network, attendance, or installer integration.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

internal static class WatchdogReview {
    const uint CREATE_SUSPENDED = 4, CREATE_NO_WINDOW = 0x08000000;
    const uint WAIT_OBJECT_0 = 0, WAIT_TIMEOUT = 258, WAIT_FAILED = 0xffffffff;
    const uint KILL_ON_JOB_CLOSE = 0x2000;
    const uint TerminationCode = 0xB617;
    [StructLayout(LayoutKind.Sequential)] struct BasicLimits {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
        public uint LimitFlags;
        public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
        public uint ActiveProcessLimit;
        public UIntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] struct IoCounters {
        public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount,
                     ReadTransferCount, WriteTransferCount, OtherTransferCount;
    }
    [StructLayout(LayoutKind.Sequential)] struct ExtendedLimits {
        public BasicLimits BasicLimitInformation;
        public IoCounters IoInfo;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }
    [StructLayout(LayoutKind.Sequential)] struct Accounting {
        public long TotalUserTime, TotalKernelTime, ThisPeriodTotalUserTime, ThisPeriodTotalKernelTime;
        public uint TotalPageFaultCount, TotalProcesses, ActiveProcesses, TotalTerminatedProcesses;
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct StartupInfo {
        public uint cb;
        public string lpReserved, lpDesktop, lpTitle;
        public uint dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public ushort wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {
        public IntPtr hProcess, hThread;
        public uint dwProcessId, dwThreadId;
    }
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int type, ref ExtendedLimits data, uint length);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool QueryInformationJobObject(IntPtr job, int type, out Accounting data, uint length, IntPtr retLength);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcess(string application, StringBuilder command, IntPtr processAttributes, IntPtr threadAttributes, bool inherit, uint flags, IntPtr environment, string directory, ref StartupInfo startup, out ProcessInfo pi);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetExitCodeProcess(IntPtr process, out uint exitCode);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool TerminateJobObject(IntPtr job, uint exitCode);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool TerminateProcess(IntPtr process, uint exitCode);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool CloseHandle(IntPtr handle);
    static Exception Native(string stage) { return new Win32Exception(Marshal.GetLastWin32Error(), stage); }
    static Accounting GetAccounting(IntPtr job) {
        Accounting a;
        if(!QueryInformationJobObject(job, 1, out a, (uint)Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw Native("Job accounting");
        return a;
    }
    static uint Active(IntPtr job) { return GetAccounting(job).ActiveProcesses; }
    static void StopJobAndConfirm(IntPtr job) {
        if(Active(job)==0) return;
        if(!TerminateJobObject(job, TerminationCode)) throw Native("Terminate job");
        Stopwatch sw=Stopwatch.StartNew();
        while(Active(job)!=0 && sw.ElapsedMilliseconds<5000) Thread.Sleep(20);
        if(Active(job)!=0) throw new InvalidOperationException("Job cleanup not confirmed");
    }
    sealed class Result {
        public string Outcome;
        public uint ExitCode;
        public long ElapsedMs;
        public uint ActiveAfter, TotalProcesses;
        public bool Resumed;
    }
    // Intentionally private with fixed fixture-only executable/modes. No SDK or data transport.
    static Result Run(string mode, int deadlineMs, CancellationToken token) {
        if(mode!="return" && mode!="fail" && mode!="hang" && mode!="tree" && mode!="orphan") throw new ArgumentException("Fixture mode only");
        if(deadlineMs<100 || deadlineMs>10000) throw new ArgumentException("Bounded fixture duration only");
        Stopwatch sw=Stopwatch.StartNew();
        if(token.IsCancellationRequested) return new Result{Outcome="cancelled",ElapsedMs=sw.ElapsedMilliseconds,ActiveAfter=0};
        string exe=System.Reflection.Assembly.GetExecutingAssembly().Location;
        IntPtr job=IntPtr.Zero; ProcessInfo pi=new ProcessInfo(); bool assigned=false;
        Result result=new Result{Outcome="error"};
        try {
            job=CreateJobObject(IntPtr.Zero,null); if(job==IntPtr.Zero) throw Native("Create job");
            ExtendedLimits lim=new ExtendedLimits(); lim.BasicLimitInformation.LimitFlags=KILL_ON_JOB_CLOSE;
            if(!SetInformationJobObject(job,9,ref lim,(uint)Marshal.SizeOf(typeof(ExtendedLimits)))) throw Native("Configure job");
            StartupInfo si=new StartupInfo(); si.cb=(uint)Marshal.SizeOf(typeof(StartupInfo));
            // Create suspended: the fixture cannot execute or spawn before it is contained.
            if(!CreateProcess(exe,new StringBuilder("\""+exe+"\" --fixture-"+mode),IntPtr.Zero,IntPtr.Zero,false,CREATE_SUSPENDED|CREATE_NO_WINDOW,IntPtr.Zero,System.IO.Path.GetDirectoryName(exe),ref si,out pi)) throw Native("Create suspended fixture");
            if(!AssignProcessToJobObject(job,pi.hProcess)) throw Native("Assign suspended fixture");
            assigned=true;
            if(token.IsCancellationRequested) result.Outcome="cancelled";
            else if(sw.ElapsedMilliseconds>=deadlineMs) result.Outcome="deadline";
            else {
                if(ResumeThread(pi.hThread)==WAIT_FAILED) throw Native("Resume contained fixture");
                result.Resumed=true;
                for(;;) {
                    // Cancellation and timeout take precedence over a late success.
                    if(token.IsCancellationRequested) {result.Outcome="cancelled";break;}
                    long left=deadlineMs-sw.ElapsedMilliseconds;
                    if(left<=0) {result.Outcome="deadline";break;}
                    uint wr=WaitForSingleObject(pi.hProcess,(uint)Math.Min(20,left));
                    if(wr==WAIT_OBJECT_0) {
                        if(token.IsCancellationRequested) result.Outcome="cancelled";
                        else if(sw.ElapsedMilliseconds>=deadlineMs) result.Outcome="deadline";
                        else {
                            if(!GetExitCodeProcess(pi.hProcess,out result.ExitCode)) throw Native("Read fixture exit");
                            result.Outcome=result.ExitCode==0 ? "completed" : "failed";
                            // A root that exits while descendants remain cannot report success.
                            long accountingUntil=Math.Min(deadlineMs,sw.ElapsedMilliseconds+150);
                            while(Active(job)!=0 && sw.ElapsedMilliseconds<accountingUntil && !token.IsCancellationRequested) Thread.Sleep(10);
                            if(token.IsCancellationRequested) result.Outcome="cancelled";
                            else if(sw.ElapsedMilliseconds>=deadlineMs) result.Outcome="deadline";
                            else if(Active(job)!=0) result.Outcome="descendant";
                        }
                        break;
                    }
                    if(wr!=WAIT_TIMEOUT) throw Native("Wait fixture");
                }
            }
        } finally {
            try {
                if(assigned) {StopJobAndConfirm(job); Accounting accounting=GetAccounting(job); result.ActiveAfter=accounting.ActiveProcesses; result.TotalProcesses=accounting.TotalProcesses;}
                else if(pi.hProcess!=IntPtr.Zero) {
                    // Assignment failed; process never resumed, but must be terminated.
                    if(!TerminateProcess(pi.hProcess,TerminationCode) || WaitForSingleObject(pi.hProcess,5000)!=WAIT_OBJECT_0) throw new InvalidOperationException("Suspended fixture cleanup not confirmed");
                }
            } finally {
                if(pi.hThread!=IntPtr.Zero) CloseHandle(pi.hThread);
                if(pi.hProcess!=IntPtr.Zero) CloseHandle(pi.hProcess);
                if(job!=IntPtr.Zero) CloseHandle(job); // kill-on-close is the final backstop
            }
        }
        result.ElapsedMs=sw.ElapsedMilliseconds;
        return result;
    }
    static void Check(string name, Result r, string expected, uint minProcesses=0, bool resumed=false) {
        if(r.Outcome!=expected || r.ActiveAfter!=0 || r.ElapsedMs>15000 || r.TotalProcesses<minProcesses || (resumed && !r.Resumed)) throw new Exception(name+": "+r.Outcome+", active="+r.ActiveAfter);
        Console.WriteLine("PASS: "+name+" ("+r.Outcome+", active="+r.ActiveAfter+", processes="+r.TotalProcesses+", elapsed="+r.ElapsedMs+"ms)");
    }
    static int Main(string[] args) {
        if(args.Length!=1) return 2;
        switch(args[0]) {
            case "--fixture-return": return 0;
            case "--fixture-fail": return 17;
            case "--fixture-hang": Thread.Sleep(Timeout.Infinite);return 3;
            case "--fixture-tree":
            case "--fixture-orphan":
                using(Process child=Process.Start(new ProcessStartInfo(System.Reflection.Assembly.GetExecutingAssembly().Location,"--fixture-hang") {UseShellExecute=false,CreateNoWindow=true})) {
                    if(child==null) return 4;
                    if(args[0]=="--fixture-tree") Thread.Sleep(Timeout.Infinite);
                }
                return 0;
            case "--selftest": break;
            default: return 2;
        }
        Check("successful bounded process",Run("return",5000,CancellationToken.None),"completed");
        Check("nonzero exit fails closed",Run("fail",5000,CancellationToken.None),"failed");
        Check("hung process deadline",Run("hang",900,CancellationToken.None),"deadline");
        using(CancellationTokenSource c=new CancellationTokenSource()) { c.Cancel(); Check("already cancelled",Run("hang",5000,c.Token),"cancelled"); }
        using(CancellationTokenSource c=new CancellationTokenSource()) { c.CancelAfter(500); Check("in-flight cancellation",Run("hang",5000,c.Token),"cancelled",1,true); }
        Check("hung process tree containment",Run("tree",2000,CancellationToken.None),"deadline",2,true);
        Check("root exits with hanging descendant",Run("orphan",5000,CancellationToken.None),"descendant",2,true);
        Check("subsequent process remains usable",Run("return",5000,CancellationToken.None),"completed");
        return 0;
    }
}
