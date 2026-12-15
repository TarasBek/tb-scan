#!/usr/bin/env python3
"""Patch SANE's sanei/sanei_usb.c so it can use a USB device handed over by
Android's UsbManager (file descriptor in env SANE_USB_ANDROID_FD) through
libusb_wrap_sys_device(), instead of enumerating /dev/bus/usb (not allowed on Android)."""
import sys, re

path = sys.argv[1]
s = open(path, encoding="utf-8").read()

def sub_once(old, new, count=1):
    global s
    n = s.count(old)
    if n != count:
        sys.exit(f"patch failed: expected {count} occurrence(s), found {n}: {old[:70]!r}")
    s = s.replace(old, new)

# 1. globals + helper (after the libusb context declaration)
m = re.search(r"\nstatic libusb_context \*sanei_usb_ctx;\n", s)
if not m:
    sys.exit("patch failed: sanei_usb_ctx declaration not found")
s = s[:m.end()] + """
/* --- Android support (TB Scan) --- */
static int android_fd = -1;
static libusb_device_handle *android_handle = NULL;

static void
sanei_lu_close (libusb_device_handle *h)
{
  if (h && h != android_handle)
    libusb_close (h);
}
/* --- end Android support --- */
""" + s[m.end():]

# 2. init: read env, disable device discovery before libusb_init
sub_once("""      DBG (4, "%s: initializing libusb-1.0\\n", __func__);
      ret = libusb_init (&sanei_usb_ctx);""",
"""      DBG (4, "%s: initializing libusb-1.0\\n", __func__);
      {
        const char *afd = getenv ("SANE_USB_ANDROID_FD");
        android_fd = afd ? atoi (afd) : -1;
        android_handle = NULL;
        if (android_fd >= 0)
          {
            DBG (1, "%s: Android mode, USB fd %d\\n", __func__, android_fd);
            libusb_set_option (NULL, LIBUSB_OPTION_NO_DEVICE_DISCOVERY);
          }
      }
      ret = libusb_init (&sanei_usb_ctx);""")

# 3. scan devices: use the wrapped device instead of the device list
sub_once("""  ndev = libusb_get_device_list (sanei_usb_ctx, &devlist);
  if (ndev < 0)""",
"""  libusb_device *android_list[2];
  if (android_fd >= 0)
    {
      if (!android_handle)
        {
          ret = libusb_wrap_sys_device (sanei_usb_ctx, (intptr_t) android_fd,
                                        &android_handle);
          if (ret < 0)
            {
              DBG (1, "%s: libusb_wrap_sys_device(%d) failed: %s\\n", __func__,
                   android_fd, sanei_libusb_strerror (ret));
              android_handle = NULL;
              return;
            }
        }
      android_list[0] = libusb_get_device (android_handle);
      android_list[1] = NULL;
      devlist = android_list;
      ndev = 1;
    }
  else
    ndev = libusb_get_device_list (sanei_usb_ctx, &devlist);
  if (ndev < 0)""")

sub_once("""      ret = libusb_open (dev, &hdl);
      if (ret < 0)
	{
	  DBG (1,
	       "%s: skipping device""",
"""      if (android_handle && dev == libusb_get_device (android_handle))
        {
          hdl = android_handle;
          ret = 0;
        }
      else
        ret = libusb_open (dev, &hdl);
      if (ret < 0)
	{
	  DBG (1,
	       "%s: skipping device""")

sub_once("""      ret = libusb_get_configuration (hdl, &config);

      libusb_close (hdl);""",
"""      ret = libusb_get_configuration (hdl, &config);

      sanei_lu_close (hdl);""")

sub_once("""  libusb_free_device_list (devlist, 1);

}""",
"""  if (android_fd < 0)
    libusb_free_device_list (devlist, 1);

}""")

# 4. open: reuse wrapped handle
sub_once("""      result = libusb_open (dev, &devices[devcount].lu_handle);""",
"""      if (android_handle && dev == libusb_get_device (android_handle))
        {
          devices[devcount].lu_handle = android_handle;
          result = 0;
        }
      else
        result = libusb_open (dev, &devices[devcount].lu_handle);""")

# 5. never close the wrapped handle from close paths
n = s.count("libusb_close (devices[")
if n < 3:
    sys.exit(f"patch failed: expected >=3 libusb_close(devices[...]) calls, found {n}")
s = s.replace("libusb_close (devices[", "sanei_lu_close (devices[")

# 6. exit: close the wrapped handle before libusb_exit
sub_once("""          libusb_exit (sanei_usb_ctx);""",
"""          if (android_handle)
            {
              libusb_close (android_handle);
              android_handle = NULL;
            }
          libusb_exit (sanei_usb_ctx);""")

open(path, "w", encoding="utf-8").write(s)
print("sanei_usb.c patched for Android")
