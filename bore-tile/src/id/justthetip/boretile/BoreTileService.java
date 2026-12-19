package id.justthetip.boretile;

import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.widget.Toast;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class BoreTileService extends TileService {
    private static final ExecutorService EXEC = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private Toast lastToast;

    @Override
    public void onStartListening() {
        super.onStartListening();
        EXEC.execute(() -> {
            BoreController.State state = BoreController.queryStatus();
            mainHandler.post(() -> applyState(state, false));
        });
    }

    @Override
    public void onClick() {
        super.onClick();
        EXEC.execute(() -> {
            BoreController.State state = BoreController.cycleMode();
            mainHandler.post(() -> applyState(state, true));
        });
    }

    private void applyState(BoreController.State state, boolean showFeedback) {
        Tile tile = getQsTile();
        if (tile == null) return;

        int iconRes;
        String label;
        String toastMsg;

        if (!state.hasRoot) {
            iconRes = R.drawable.ic_bore_off;
            label = "BORE: No Root";
            toastMsg = "JustTheTip BORE: Grant root in KSU-Next Manager";
        } else if (!state.supported) {
            iconRes = R.drawable.ic_bore_off;
            label = "No BORE";
            toastMsg = "JustTheTip BORE: Not supported by running kernel";
        } else if (BoreController.MODE_ON.equals(state.mode)) {
            iconRes = R.drawable.ic_bore_on;
            label = "BORE: On";
            toastMsg = "BORE: Enabled (Force On)";
        } else if (BoreController.MODE_OFF.equals(state.mode)) {
            iconRes = R.drawable.ic_bore_off;
            label = "BORE: Off";
            toastMsg = "BORE: Disabled (Stock EEVDF)";
        } else {
            iconRes = R.drawable.ic_bore_auto;
            label = state.boreActive ? "BORE: Game" : "BORE: Auto";
            toastMsg = state.boreActive
                ? "BORE: Auto (WildBoost Active)"
                : "BORE: Auto (WildBoost)";
        }

        tile.setIcon(Icon.createWithResource(this, iconRes));
        tile.setLabel(label);

        if (Build.VERSION.SDK_INT >= 29) {
            tile.setSubtitle(state.subtitle());
        }

        if (!state.hasRoot) {
            tile.setState(Tile.STATE_INACTIVE);
        } else if (!state.supported) {
            tile.setState(Tile.STATE_UNAVAILABLE);
        } else {
            tile.setState(state.isTileHighlighted() ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        }
        tile.updateTile();

        if (showFeedback) {
            if (lastToast != null) {
                lastToast.cancel();
            }
            lastToast = Toast.makeText(getApplicationContext(), toastMsg, Toast.LENGTH_SHORT);
            lastToast.show();
        }
    }
}
