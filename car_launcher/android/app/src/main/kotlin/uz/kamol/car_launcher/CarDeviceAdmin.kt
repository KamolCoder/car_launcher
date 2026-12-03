package uz.kamol.car_launcher

import android.app.admin.DeviceAdminReceiver

/** Device admin with the single "force-lock" policy: lets us turn the screen off on ignition OFF. */
class CarDeviceAdmin : DeviceAdminReceiver()
