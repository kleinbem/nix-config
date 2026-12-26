# Frigate's closure settings, shared by orin-nano and the container factory,
# which builds the closure orin-nano runs (container-parity-orin-nano compares them).
{
  detector = "cpu"; # temp — bundled CPU model; target is "tensorrt"
  enableGPU = false; # temp — no GPU passthrough during the smoke test
  jetson = false; # temp — no Tegra /dev/nv* binds (target is true)
  innerConfig.services.frigate.settings = {
    # MQTT → Home Assistant. Off during the smoke test (hass-pi broker not
    # wired yet); the target values are kept here for when it goes on.
    mqtt = {
      host = "10.85.46.10"; # hass-pi
      enabled = false;
    };

    # No cameras yet; Frigate starts fine with an empty set. Target camera
    # (cameras VLAN; creds via {FRIGATE_RTSP_*}, never inline):
    #   cameras.front_door.ffmpeg.inputs = [{
    #     path = "rtsp://{FRIGATE_RTSP_USER}:{FRIGATE_RTSP_PASSWORD}@10.0.30.100:554/stream1";
    #     roles = [ "detect" "record" ];
    #   }];
    #   cameras.front_door.detect.enabled = true;
    #   cameras.front_door.record.enabled = true;
    cameras = { };

    # --- Detection settings ---
    objects.track = [
      "person"
      "car"
      "dog"
    ];

    # --- Birdseye (Combined View) ---
    birdseye = {
      enabled = true;
      mode = "continuous"; # Always show cameras in the grid
      width = 1280;
      height = 720;
    };

    # --- Global Recording & Retention ---
    record = {
      enabled = true;
      retain = {
        days = 7; # Keep 7 days of continuous recording (if enabled per camera)
        mode = "all";
      };
      events = {
        retain = {
          default = 14; # Keep 14 days of motion-detected events
          mode = "active_objects"; # Prioritize storing actual objects
        };
      };
    };

    # --- Snapshots (High Res Events) ---
    snapshots = {
      enabled = true;
      timestamp = true;
      bounding_box = true;
      retain.default = 14;
    };
  };
}
