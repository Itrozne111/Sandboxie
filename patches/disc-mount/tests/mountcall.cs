// Used by Run-DiscTests.ps1, run inside a box: sends one MSGID_DISC_MOUNT for an image path the way
// SbieDll's automatic mount does, and writes "status XXXXXXXX letter L" to <out>.
//   mountcall.exe <out> <image path>
// Layout of DISC_MOUNT_REQ (core/svc/DiscWire.h): header 8, boxname 40 WCHARs, session_id 88, flags 92,
// count 96, letters 100, path_ofs 116, data 148.
using System; using System.IO; using System.Runtime.InteropServices; using System.Text;
public static class MountCall {
  [DllImport("SbieDll.dll")] static extern IntPtr SbieDll_CallServer(IntPtr req);
  public static int Main(string[] a) {
    byte[] path = Encoding.Unicode.GetBytes(a[1] + "\0");
    int len = 148 + path.Length;
    byte[] req = new byte[len];
    BitConverter.GetBytes(len).CopyTo(req, 0);
    BitConverter.GetBytes(0x2001).CopyTo(req, 4);      // MSGID_DISC_MOUNT
    BitConverter.GetBytes(1).CopyTo(req, 96);          // count
    BitConverter.GetBytes(148).CopyTo(req, 116);       // path_ofs[0]
    path.CopyTo(req, 148);
    var h = GCHandle.Alloc(req, GCHandleType.Pinned);
    IntPtr rpl = SbieDll_CallServer(h.AddrOfPinnedObject());
    h.Free();
    string res = rpl == IntPtr.Zero ? "status NULL"
        : string.Format("status {0:X8} letter {1}", Marshal.ReadInt32(rpl, 4),
                        Marshal.ReadInt32(rpl, 0) >= 14 && Marshal.ReadInt32(rpl, 8) > 0 ? ((char)Marshal.ReadInt16(rpl, 12)).ToString() : "-");
    File.WriteAllText(a[0], res);
    return 0;
  }
}
