package id.justthetip.boretile;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.concurrent.TimeUnit;

public final class BoreController {
    public static final String MODE_AUTO = "auto";
    public static final String MODE_ON = "on";
    public static final String MODE_OFF = "off";

    private static final String TUNING_SCRIPT = "/data/adb/service.d/99-justthetip-tuning.sh";
    private static final String MODE_FILE = "/data/adb/justthetip_bore.mode";
    private static final String BORE_NODE = "/proc/sys/kernel/sched_bore";

    public static final class State {
        public final boolean hasRoot;
        public final boolean supported;
        public final String mode;
        public final boolean boreActive;
        public final boolean boosting;

        public State(boolean hasRoot, boolean supported, String mode,
                     boolean boreActive, boolean boosting) {
            this.hasRoot = hasRoot;
            this.supported = supported;
            this.mode = mode;
            this.boreActive = boreActive;
            this.boosting = boosting;
        }

        public static State noRoot() {
            return new State(false, false, MODE_AUTO, false, false);
        }

        public String subtitle() {
            if (!hasRoot) return "Grant Root";
            if (!supported) return "No BORE";
            if (MODE_ON.equals(mode)) return "Enabled";
            if (MODE_OFF.equals(mode)) return "Disabled";
            return boreActive ? "Auto \u00b7 Gaming" : "Auto \u00b7 Idle";
        }

        public boolean isTileHighlighted() {
            if (!hasRoot || !supported) return false;
            if (MODE_ON.equals(mode)) return true;
            if (MODE_OFF.equals(mode)) return false;
            return boreActive;
        }
    }

    private BoreController() {}

    public static State queryStatus() {
        String cmd =
            "if [ -f '" + TUNING_SCRIPT + "' ]; then " +
            "  sh '" + TUNING_SCRIPT + "' --bore-status; " +
            "else " +
            "  m=$(cat '" + MODE_FILE + "' 2>/dev/null | tr -d '\\r\\n '); " +
            "  case \"$m\" in auto|on|off) ;; *) m=auto ;; esac; " +
            "  if [ -r '" + BORE_NODE + "' ]; then b=$(cat '" + BORE_NODE + "' 2>/dev/null | tr -d '\\r\\n '); else b=unsupported; fi; " +
            "  g=$(settings get secure gb_boosting 2>/dev/null | tr -d '\\r\\n '); [ \"$g\" = \"1\" ] || g=0; " +
            "  echo \"mode=$m bore=$b boosting=$g\"; " +
            "fi";
        return runAndParse(cmd);
    }

    public static State setMode(String mode) {
        String safeMode;
        if (MODE_ON.equals(mode)) {
            safeMode = MODE_ON;
        } else if (MODE_OFF.equals(mode)) {
            safeMode = MODE_OFF;
        } else {
            safeMode = MODE_AUTO;
        }

        String cmd =
            "if [ -f '" + TUNING_SCRIPT + "' ]; then " +
            "  sh '" + TUNING_SCRIPT + "' --bore-mode '" + safeMode + "'; " +
            "else " +
            "  mkdir -p /data/adb 2>/dev/null; " +
            "  printf '%s\\n' '" + safeMode + "' > '" + MODE_FILE + "'; " +
            "  chmod 0644 '" + MODE_FILE + "' 2>/dev/null; " +
            "  g=$(settings get secure gb_boosting 2>/dev/null | tr -d '\\r\\n '); [ \"$g\" = \"1\" ] || g=0; " +
            "  if [ -w '" + BORE_NODE + "' ]; then " +
            "    case '" + safeMode + "' in " +
            "      on)  echo 1 > '" + BORE_NODE + "' ;; " +
            "      off) echo 0 > '" + BORE_NODE + "' ;; " +
            "      *)   echo \"$g\" > '" + BORE_NODE + "' ;; " +
            "    esac; " +
            "    b=$(cat '" + BORE_NODE + "' 2>/dev/null | tr -d '\\r\\n '); " +
            "  else b=unsupported; fi; " +
            "  echo \"mode=" + safeMode + " bore=$b boosting=$g\"; " +
            "fi";
        return runAndParse(cmd);
    }

    public static State cycleMode() {
        String cmd =
            "if [ -f '" + TUNING_SCRIPT + "' ]; then " +
            "  sh '" + TUNING_SCRIPT + "' --cycle-bore; " +
            "else " +
            "  m=$(cat '" + MODE_FILE + "' 2>/dev/null | tr -d '\\r\\n '); " +
            "  case \"$m\" in auto) n=on ;; on) n=off ;; *) n=auto ;; esac; " +
            "  mkdir -p /data/adb 2>/dev/null; " +
            "  printf '%s\\n' \"$n\" > '" + MODE_FILE + "'; " +
            "  chmod 0644 '" + MODE_FILE + "' 2>/dev/null; " +
            "  g=$(settings get secure gb_boosting 2>/dev/null | tr -d '\\r\\n '); [ \"$g\" = \"1\" ] || g=0; " +
            "  if [ -w '" + BORE_NODE + "' ]; then " +
            "    case \"$n\" in " +
            "      on)  echo 1 > '" + BORE_NODE + "' ;; " +
            "      off) echo 0 > '" + BORE_NODE + "' ;; " +
            "      *)   echo \"$g\" > '" + BORE_NODE + "' ;; " +
            "    esac; " +
            "    b=$(cat '" + BORE_NODE + "' 2>/dev/null | tr -d '\\r\\n '); " +
            "  else b=unsupported; fi; " +
            "  echo \"mode=$n bore=$b boosting=$g\"; " +
            "fi";
        return runAndParse(cmd);
    }

    private static State runAndParse(String shellCmd) {
        Process proc = null;
        try {
            proc = new ProcessBuilder("su", "-c", shellCmd)
                .redirectErrorStream(true)
                .start();
            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(
                    new InputStreamReader(proc.getInputStream()))) {
                String line;
                while ((line = br.readLine()) != null) {
                    if (sb.length() > 0) sb.append('\n');
                    sb.append(line.trim());
                }
            }
            if (!proc.waitFor(5, TimeUnit.SECONDS)) {
                proc.destroyForcibly();
                return State.noRoot();
            }
            if (proc.exitValue() != 0) {
                return State.noRoot();
            }
            return parseOutput(sb.toString());
        } catch (Exception e) {
            return State.noRoot();
        } finally {
            if (proc != null) {
                proc.destroy();
            }
        }
    }

    private static State parseOutput(String out) {
        if (out == null || out.isEmpty()) {
            return State.noRoot();
        }
        String mode = MODE_AUTO;
        String bore = "unsupported";
        boolean boosting = false;
        boolean parsedAny = false;

        for (String token : out.split("\\s+")) {
            if (token.startsWith("mode=")) {
                String val = token.substring(5);
                if (MODE_ON.equals(val) || MODE_OFF.equals(val) || MODE_AUTO.equals(val)) {
                    mode = val;
                }
                parsedAny = true;
            } else if (token.startsWith("bore=")) {
                bore = token.substring(5);
                parsedAny = true;
            } else if (token.startsWith("boosting=")) {
                boosting = "1".equals(token.substring(9));
                parsedAny = true;
            }
        }
        if (!parsedAny) {
            return State.noRoot();
        }
        boolean supported = "0".equals(bore) || "1".equals(bore);
        boolean boreActive = "1".equals(bore);
        return new State(true, supported, mode, boreActive, boosting);
    }
}
