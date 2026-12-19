package id.justthetip.boretile;

import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class BoreTileService extends TileService {
    private static final ExecutorService EXEC = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    @Override
    public void onStartListening() {
        super.onStartListening();
        EXEC.execute(() -> {
            BoreController.State state = BoreController.queryStatus();
            mainHandler.post(() -> applyState(state));
        });
    }

    @Override
    public void onClick() {
        super.onClick();
        EXEC.execute(() -> {
            BoreController.State state = BoreController.cycleMode();
            mainHandler.post(() -> applyState(state));
        });
    }

    private void applyState(BoreController.State state) {
        Tile tile = getQsTile();
        if (tile == null) return;

        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_bore_tile));
        tile.setLabel(getString(R.string.tile_label));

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
    }
}
