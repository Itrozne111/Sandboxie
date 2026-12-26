// Used by Run-DiscTests.ps1, run inside a box: tries to read a file by any path (also \\?\GLOBALROOT\Device\...)
// with CreateFileW (the .NET Framework file APIs reject GLOBALROOT paths).  Exit code 0 = read, 1 = open
// failed, 2 = read failed, so the result also gets out of a box whose files are sandboxed.  With an <out>
// other than "-", the text read (or "ERR <Win32 error>") goes there too.
//   readfile.exe <out|-> <path>
using System; using System.IO; using System.Runtime.InteropServices; using System.Text;
public static class ReadFileTool {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool ReadFile(IntPtr h, byte[] buf, int len, out int read, IntPtr overlapped);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static int Main(string[] a) {
    string res; int code;
    IntPtr h = CreateFileW(a[1], 0x80000000, 7, IntPtr.Zero, 3, 0, IntPtr.Zero);   // GENERIC_READ, share all, OPEN_EXISTING
    if (h == new IntPtr(-1)) { res = "ERR " + Marshal.GetLastWin32Error(); code = 1; }
    else {
      var buf = new byte[4096]; int n;
      if (ReadFile(h, buf, buf.Length, out n, IntPtr.Zero)) { res = Encoding.ASCII.GetString(buf, 0, n).Trim(); code = 0; }
      else { res = "ERR read " + Marshal.GetLastWin32Error(); code = 2; }
      CloseHandle(h);
    }
    if (a[0] != "-")
      File.WriteAllText(a[0], res);
    return code;
  }
}
