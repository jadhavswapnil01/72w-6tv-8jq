"""Long work on the graphics card empties a laptop's battery within the hour: when it runs low, the work waits for the
charger instead of ending with the computer switching off."""
import ctypes
import sys
import time

LOW = 30                                          # percent


class _Status(ctypes.Structure):                  # SYSTEM_POWER_STATUS of Windows
    _fields_ = [("mains", ctypes.c_ubyte), ("flag", ctypes.c_ubyte), ("percent", ctypes.c_ubyte), ("saver", ctypes.c_ubyte),
                ("left_s", ctypes.c_ulong), ("full_s", ctypes.c_ulong)]


def wait() -> None:
    """Returns at once on mains, without a battery, and on other systems."""
    told = False
    while sys.platform == "win32":
        now = _Status()
        if not ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(now)) or now.mains != 0 or now.percent >= LOW:
            return
        if not told:
            print(f"  on battery with {now.percent} % left: waiting for the charger", flush=True)
        told = True
        time.sleep(15)
