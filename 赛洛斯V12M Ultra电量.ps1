$source = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class ScyroxV12Hid
{
    public sealed class Reading
    {
        public bool Success;
        public bool Online;
        public bool Charging;
        public int Percent;
        public string Error;
    }

    private const uint DIGCF_PRESENT = 0x02;
    private const uint DIGCF_DEVICEINTERFACE = 0x10;
    private const uint GENERIC_READ = 0x80000000;
    private const uint GENERIC_WRITE = 0x40000000;
    private const uint FILE_SHARE_READ = 0x01;
    private const uint FILE_SHARE_WRITE = 0x02;
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_FLAG_OVERLAPPED = 0x40000000;
    private const int ERROR_IO_PENDING = 997;
    private const int HIDP_STATUS_SUCCESS = 0x00110000;
    private static readonly IntPtr InvalidHandle = new IntPtr(-1);
    private static int lastError;

    [StructLayout(LayoutKind.Sequential)]
    private struct SP_DEVICE_INTERFACE_DATA
    {
        public int cbSize;
        public Guid InterfaceClassGuid;
        public uint Flags;
        public UIntPtr Reserved;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HIDD_ATTRIBUTES
    {
        public int Size;
        public ushort VendorID;
        public ushort ProductID;
        public ushort VersionNumber;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HIDP_CAPS
    {
        public ushort Usage;
        public ushort UsagePage;
        public ushort InputReportByteLength;
        public ushort OutputReportByteLength;
        public ushort FeatureReportByteLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)]
        public ushort[] Reserved;
        public ushort NumberLinkCollectionNodes;
        public ushort NumberInputButtonCaps;
        public ushort NumberInputValueCaps;
        public ushort NumberInputDataIndices;
        public ushort NumberOutputButtonCaps;
        public ushort NumberOutputValueCaps;
        public ushort NumberOutputDataIndices;
        public ushort NumberFeatureButtonCaps;
        public ushort NumberFeatureValueCaps;
        public ushort NumberFeatureDataIndices;
    }

    [DllImport("hid.dll")]
    private static extern void HidD_GetHidGuid(out Guid guid);

    [DllImport("hid.dll", SetLastError = true)]
    private static extern bool HidD_GetAttributes(IntPtr handle, ref HIDD_ATTRIBUTES attributes);

    [DllImport("hid.dll", SetLastError = true)]
    private static extern bool HidD_GetPreparsedData(IntPtr handle, out IntPtr preparsedData);

    [DllImport("hid.dll")]
    private static extern bool HidD_FreePreparsedData(IntPtr preparsedData);

    [DllImport("hid.dll")]
    private static extern int HidP_GetCaps(IntPtr preparsedData, ref HIDP_CAPS capabilities);

    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern IntPtr SetupDiGetClassDevs(ref Guid classGuid, IntPtr enumerator, IntPtr parent, uint flags);

    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr deviceInfoData, ref Guid interfaceGuid, uint index, ref SP_DEVICE_INTERFACE_DATA interfaceData);

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr set, ref SP_DEVICE_INTERFACE_DATA interfaceData, IntPtr detail, uint detailSize, out uint requiredSize, IntPtr deviceInfoData);

    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateFile(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateEvent(IntPtr security, bool manualReset, bool initialState, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool WriteFile(IntPtr handle, IntPtr buffer, uint length, out uint written, ref NativeOverlapped overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadFile(IntPtr handle, IntPtr buffer, uint length, out uint read, ref NativeOverlapped overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetOverlappedResult(IntPtr handle, ref NativeOverlapped overlapped, out uint transferred, bool wait);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CancelIoEx(IntPtr handle, ref NativeOverlapped overlapped);

    private static string GetDevicePath(IntPtr set, ref SP_DEVICE_INTERFACE_DATA interfaceData)
    {
        uint required;
        SetupDiGetDeviceInterfaceDetail(set, ref interfaceData, IntPtr.Zero, 0, out required, IntPtr.Zero);
        if (required == 0) return null;

        IntPtr detail = Marshal.AllocHGlobal((int)required);
        try
        {
            Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
            if (!SetupDiGetDeviceInterfaceDetail(set, ref interfaceData, detail, required, out required, IntPtr.Zero)) return null;
            return Marshal.PtrToStringUni((IntPtr)((long)detail + 4));
        }
        finally
        {
            Marshal.FreeHGlobal(detail);
        }
    }

    private static bool WriteReport(IntPtr handle, byte[] buffer, uint timeout)
    {
        IntPtr evt = CreateEvent(IntPtr.Zero, true, false, null);
        if (evt == IntPtr.Zero) return false;
        GCHandle pin = GCHandle.Alloc(buffer, GCHandleType.Pinned);
        try
        {
            NativeOverlapped overlapped = new NativeOverlapped();
            overlapped.EventHandle = evt;
            uint transferred;
            if (WriteFile(handle, pin.AddrOfPinnedObject(), (uint)buffer.Length, out transferred, ref overlapped))
                return transferred == buffer.Length;

            int error = Marshal.GetLastWin32Error();
            if (error != ERROR_IO_PENDING)
            {
                lastError = error;
                return false;
            }

            uint wait = WaitForSingleObject(evt, timeout);
            if (wait == 0 && GetOverlappedResult(handle, ref overlapped, out transferred, false))
                return transferred == buffer.Length;

            CancelIoEx(handle, ref overlapped);
            if (GetOverlappedResult(handle, ref overlapped, out transferred, true) && transferred == buffer.Length)
                return true;
            lastError = wait == 0x102 ? 1460 : Marshal.GetLastWin32Error();
            return false;
        }
        finally
        {
            pin.Free();
            CloseHandle(evt);
        }
    }

    private static int ReadReport(IntPtr handle, byte[] buffer, uint timeout)
    {
        IntPtr evt = CreateEvent(IntPtr.Zero, true, false, null);
        if (evt == IntPtr.Zero) return -1;
        GCHandle pin = GCHandle.Alloc(buffer, GCHandleType.Pinned);
        try
        {
            NativeOverlapped overlapped = new NativeOverlapped();
            overlapped.EventHandle = evt;
            uint transferred;
            if (ReadFile(handle, pin.AddrOfPinnedObject(), (uint)buffer.Length, out transferred, ref overlapped))
                return (int)transferred;

            int error = Marshal.GetLastWin32Error();
            if (error != ERROR_IO_PENDING)
            {
                lastError = error;
                return -1;
            }

            uint wait = WaitForSingleObject(evt, timeout);
            if (wait == 0 && GetOverlappedResult(handle, ref overlapped, out transferred, false))
                return (int)transferred;

            CancelIoEx(handle, ref overlapped);
            if (GetOverlappedResult(handle, ref overlapped, out transferred, true) && transferred > 0)
                return (int)transferred;
            lastError = wait == 0x102 ? 1460 : Marshal.GetLastWin32Error();
            return 0;
        }
        finally
        {
            pin.Free();
            CloseHandle(evt);
        }
    }

    private static bool IsValidReply(byte[] buffer, int length)
    {
        if (length < 64 || buffer[0] != 0x08 || buffer[1] != 0x2E || buffer[62] != 0) return false;
        int sum = 0;
        for (int i = 0; i < 63; i++) sum = (sum + buffer[i]) & 0xFF;
        return buffer[63] == sum;
    }

    public static Reading ReadBattery()
    {
        Reading result = new Reading();
        result.Percent = -1;
        lastError = 0;

        Guid hidGuid;
        HidD_GetHidGuid(out hidGuid);
        IntPtr set = SetupDiGetClassDevs(ref hidGuid, IntPtr.Zero, IntPtr.Zero, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (set == InvalidHandle)
        {
            result.Error = "无法枚举 HID 设备";
            return result;
        }

        bool receiverFound = false;
        try
        {
            for (uint index = 0; ; index++)
            {
                SP_DEVICE_INTERFACE_DATA interfaceData = new SP_DEVICE_INTERFACE_DATA();
                interfaceData.cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
                if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref hidGuid, index, ref interfaceData)) break;

                string path = GetDevicePath(set, ref interfaceData);
                if (path == null || path.IndexOf("vid_395a&pid_000a", StringComparison.OrdinalIgnoreCase) < 0) continue;
                receiverFound = true;

                IntPtr handle = CreateFile(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, IntPtr.Zero);
                if (handle == InvalidHandle)
                {
                    lastError = Marshal.GetLastWin32Error();
                    continue;
                }

                IntPtr preparsed = IntPtr.Zero;
                try
                {
                    HIDD_ATTRIBUTES attributes = new HIDD_ATTRIBUTES();
                    attributes.Size = Marshal.SizeOf(typeof(HIDD_ATTRIBUTES));
                    if (!HidD_GetAttributes(handle, ref attributes) || attributes.VendorID != 0x395A || attributes.ProductID != 0x000A) continue;
                    if (!HidD_GetPreparsedData(handle, out preparsed)) continue;

                    HIDP_CAPS caps = new HIDP_CAPS();
                    caps.Reserved = new ushort[17];
                    if (HidP_GetCaps(preparsed, ref caps) != HIDP_STATUS_SUCCESS || caps.UsagePage != 0xFF00 ||
                        caps.InputReportByteLength < 64 || caps.OutputReportByteLength < 64) continue;

                    byte[] request = new byte[caps.OutputReportByteLength];
                    request[0] = 0x08;
                    request[1] = 0x2E;
                    int sum = 0;
                    for (int i = 0; i < 63; i++) sum = (sum + request[i]) & 0xFF;
                    request[63] = (byte)sum;

                    for (int attempt = 0; attempt < 2; attempt++)
                    {
                        for (int drain = 0; drain < 16; drain++)
                        {
                            byte[] discard = new byte[caps.InputReportByteLength];
                            if (ReadReport(handle, discard, 8) <= 0) break;
                        }

                        if (!WriteReport(handle, request, 250)) break;
                        for (int read = 0; read < 5; read++)
                        {
                            byte[] response = new byte[caps.InputReportByteLength];
                            int length = ReadReport(handle, response, 200);
                            if (!IsValidReply(response, length)) continue;

                            result.Success = true;
                            result.Percent = Math.Min(100, (int)response[4]);
                            result.Charging = response[5] == 1;
                            result.Online = response[6] == 1;
                            return result;
                        }
                    }
                }
                finally
                {
                    if (preparsed != IntPtr.Zero) HidD_FreePreparsedData(preparsed);
                    CloseHandle(handle);
                }
            }
        }
        finally
        {
            SetupDiDestroyDeviceInfoList(set);
        }

        if (!receiverFound) result.Error = "未找到 2.4G 接收器";
        else if (lastError != 0) result.Error = "电量读取失败，Windows 错误 " + lastError;
        else result.Error = "接收器未返回有效电量";
        return result;
    }
}
'@

if (-not ('ScyroxV12Hid' -as [type])) {
    Add-Type -TypeDefinition $source -Language CSharp
}

try {
    $reading = [ScyroxV12Hid]::ReadBattery()
    if ($reading.Success -and $reading.Online) {
        $percent = $reading.Percent
        $color = if ($percent -le 20) { 'red' } elseif ($percent -le 40) { 'orange' } else { 'green' }
        $state = if ($reading.Charging -and $percent -ge 100) { ' · 已充满' } elseif ($reading.Charging) { ' · 充电中' } else { '' }
        $batteryIcon = if ($reading.Charging) { '🔌' } else { '🔋' }

        "赛洛斯 V12 M Ultra | icon=🖱️"
        "电量 $percent%$state | color=$color icon=$batteryIcon"
        "2.4G 已连接 | color=green icon=📶"
    } elseif ($reading.Success) {
        "赛洛斯 V12 M Ultra | icon=🖱️"
        "接收器已连接，鼠标离线 | color=orange icon=📶"
    } else {
        "赛洛斯 V12 M Ultra | icon=🖱️"
        "$($reading.Error) | color=red icon=⚠️"
    }
} catch {
    "赛洛斯 V12 M Ultra | icon=🖱️"
    "读取失败：$($_.Exception.Message -replace '\|', '¦' -replace '[\r\n]+', ' ') | color=red icon=⚠️"
}

"刷新 | refresh=true icon=🔄"
