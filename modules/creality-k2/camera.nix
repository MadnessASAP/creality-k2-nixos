# The chamber camera: a UVC camera on the SoC's OTG port that encodes H264
# itself (stock runs it at 1920x1080, 15 fps, and sends it over WebRTC).
# go2rtc passes its H264 through to WebRTC without transcoding; nginx serves
# go2rtc's signalling under /webcam/ and Moonraker announces the camera to
# the web interfaces.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  printer = config.services.creality-k2.printer;
  cfg = printer.camera;

  device = "/dev/k2-camera";
  stream = "chamber";
  apiAddress = "127.0.0.1:1984";
  webrtcPort = 8555;

  webInterface = {
    fluidd = config.services.fluidd;
    mainsail = config.services.mainsail;
  };
in
{
  options.services.creality-k2.printer.camera = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = printer.enable;
      defaultText = lib.literalExpression "config.services.creality-k2.printer.enable";
      description = "Whether to stream the chamber camera with go2rtc.";
    };

    resolution = lib.mkOption {
      type = lib.types.strMatching "[0-9]+x[0-9]+";
      default = "1920x1080";
      description = "H264 frame size requested from the camera.";
    };

    fps = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Frame rate requested from the camera.";
    };
  };

  config = lib.mkIf cfg.enable {
    # The camera's capture node, whichever of EHCI0 (4101000) or OHCI0
    # (4101400) it enumerates on: the OTG port, routed to them in host mode.
    services.udev.extraRules = ''
      SUBSYSTEM=="video4linux", KERNELS=="4101000.usb|4101400.usb", ATTR{index}=="0", ENV{ID_V4L_CAPABILITIES}==":capture:", SYMLINK+="${lib.removePrefix "/dev/" device}"
    '';

    # v4l2-ctl, to inspect the camera's formats and controls.
    environment.systemPackages = [
      (pkgs.v4l-utils.override {
        withGUI = false;
        withBPF = false;
      })
    ];

    services.go2rtc = {
      enable = true;
      settings = {
        streams.${stream} =
          "v4l2:device?video=${device}&input_format=h264&video_size=${cfg.resolution}&framerate=${toString cfg.fps}";
        api = {
          listen = apiAddress;
          # Only what the web interfaces use: WebRTC signalling, MSE and
          # snapshots. No web UI, config editor or stream management.
          allow_paths = [
            "/api/ws"
            "/api/webrtc"
            "/api/frame.jpeg"
            "/api/stream.mp4"
          ];
        };
        # Snapshots decode one H264 keyframe to JPEG, which ffmpeg's built-in
        # codecs do. Its usual codec libraries would overfill the root slot.
        ffmpeg.bin = lib.getExe (
          pkgs.ffmpeg-headless.override {
            withHeadlessDeps = false;
          }
        );
        # UDP binds to the addresses present at startup, which is why the
        # module orders go2rtc after network-online.target.
        webrtc.listen = ":${toString webrtcPort}";
        rtsp.listen = "";
      };
    };

    services.nginx.virtualHosts = lib.mkIf (printer.webInterface != null) {
      ${webInterface.${printer.webInterface}.hostName}.locations."/webcam/" = {
        proxyPass = "http://${apiAddress}/";
        proxyWebsockets = true;
        extraConfig = ''
          proxy_buffering off;
        '';
      };
    };

    # WebRTC media; signalling goes through nginx on port 80.
    networking.firewall = {
      allowedTCPPorts = [ webrtcPort ];
      allowedUDPPorts = [ webrtcPort ];
    };

    # Fluidd and Mainsail find go2rtc's /api/ws next to stream_url.
    services.moonraker.settings."webcam ${stream}" = {
      service = "webrtc-go2rtc";
      location = "printer";
      stream_url = "/webcam/stream.html?src=${stream}";
      snapshot_url = "/webcam/api/frame.jpeg?src=${stream}";
      target_fps = cfg.fps;
      aspect_ratio = "16:9";
    };
  };
}
