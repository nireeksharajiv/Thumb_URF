/// App-side configuration that depends on how the physical glove is built.
///
/// Values here must come from the verified hardware build, never from
/// guesses. See docs/hardware/WIRING_AND_PINS.md.
library;

/// An MPU6050 sensor axis (the sensor's own x, y, z).
enum ImuAxis { x, y, z }

/// Which MPU6050 gyroscope axis measures thumb flexion, and its sign.
///
/// This depends entirely on where and how the MPU6050 is mounted on the
/// glove. With [sign] = 1, a positive gyro reading on [axis] is reported as
/// positive angular velocity; with -1 it is inverted.
class ThumbFlexionGyroAxis {
  const ThumbFlexionGyroAxis(this.axis, {this.sign = 1})
      : assert(sign == 1 || sign == -1);

  final ImuAxis axis;
  final int sign;
}

/// The flexion gyro axis for the production glove.
///
/// **Not yet known**: the MPU6050's physical mounting orientation has not
/// been confirmed. While this is null, Hardware Mode rejects every reading
/// (angular velocity cannot be derived honestly). Set it once the hardware
/// team has confirmed the mounting, e.g.
/// `ThumbFlexionGyroAxis(ImuAxis.y, sign: -1)`, following the orientation
/// check in docs/hardware/HARDWARE_TEST_CHECKLIST.md.
const ThumbFlexionGyroAxis? kThumbFlexionGyroAxis = null;
