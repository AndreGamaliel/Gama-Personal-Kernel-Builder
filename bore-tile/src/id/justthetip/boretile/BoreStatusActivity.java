package id.justthetip.boretile;

import android.app.Activity;
import android.app.StatusBarManager;
import android.content.ComponentName;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.TileService;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class BoreStatusActivity extends Activity {
    private static final ExecutorService EXEC = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private TextView badgeView;
    private TextView statusDetailsView;
    private Button btnAuto;
    private Button btnOn;
    private Button btnOff;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        Window win = getWindow();
        win.setStatusBarColor(Color.parseColor("#0B0F17"));
        win.setNavigationBarColor(Color.parseColor("#0B0F17"));

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(Color.parseColor("#0B0F17"));

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(20);
        root.setPadding(pad, dp(48), pad, dp(32));

        // Header
        TextView title = new TextView(this);
        title.setText("JustTheTip BORE");
        title.setTextColor(Color.WHITE);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 24);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView subtitle = new TextView(this);
        subtitle.setText("BORE v7.0.2 Scheduler \u00b7 HyperOS WildBoost Control");
        subtitle.setTextColor(Color.parseColor("#94A3B8"));
        subtitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        subLp.topMargin = dp(4);
        subLp.bottomMargin = dp(20);
        root.addView(subtitle, subLp);

        // Status Card
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(18), dp(16), dp(18), dp(16));
        card.setBackground(roundRect("#131B2A", "#1E293B", 16));

        badgeView = new TextView(this);
        badgeView.setText("Checking kernel...");
        badgeView.setTextColor(Color.parseColor("#38BDF8"));
        badgeView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        badgeView.setTypeface(Typeface.DEFAULT_BOLD);
        card.addView(badgeView);

        statusDetailsView = new TextView(this);
        statusDetailsView.setText("Waiting for root shell...");
        statusDetailsView.setTextColor(Color.parseColor("#CBD5E1"));
        statusDetailsView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        statusDetailsView.setLineSpacing(dp(4), 1.0f);
        LinearLayout.LayoutParams detLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        detLp.topMargin = dp(10);
        card.addView(statusDetailsView, detLp);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cardLp.bottomMargin = dp(20);
        root.addView(card, cardLp);

        // Mode Section
        TextView modeHeader = new TextView(this);
        modeHeader.setText("SCHEDULER MODE (SYNCED WITH QS TILE)");
        modeHeader.setTextColor(Color.parseColor("#64748B"));
        modeHeader.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        modeHeader.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout.LayoutParams mhLp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        mhLp.bottomMargin = dp(10);
        root.addView(modeHeader, mhLp);

        btnAuto = makeModeButton("Auto (WildBoost)", "Enables BORE during Game Turbo / WildBoost, stock EEVDF when idle",
            () -> applyMode(BoreController.MODE_AUTO));
        btnOn = makeModeButton("Enable (Force On)", "Always keep BORE v7.0.2 active",
            () -> applyMode(BoreController.MODE_ON));
        btnOff = makeModeButton("Disable (Force Off)", "Always stay on stock EEVDF (watcher paused)",
            () -> applyMode(BoreController.MODE_OFF));

        addButtonWithMargin(root, btnAuto, dp(10));
        addButtonWithMargin(root, btnOn, dp(10));
        addButtonWithMargin(root, btnOff, dp(22));

        // Utility buttons
        if (Build.VERSION.SDK_INT >= 33) {
            Button btnAddTile = new Button(this);
            btnAddTile.setText("Add BORE Tile to Control Center");
            btnAddTile.setAllCaps(false);
            btnAddTile.setTextColor(Color.parseColor("#0B0F17"));
            btnAddTile.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
            btnAddTile.setTypeface(Typeface.DEFAULT_BOLD);
            btnAddTile.setBackground(roundRect("#38BDF8", "#38BDF8", 14));
            btnAddTile.setPadding(dp(16), dp(14), dp(16), dp(14));
            btnAddTile.setOnClickListener(v -> requestAddQsTile());
            addButtonWithMargin(root, btnAddTile, dp(10));
        }

        Button btnRefresh = new Button(this);
        btnRefresh.setText("Refresh Status");
        btnRefresh.setAllCaps(false);
        btnRefresh.setTextColor(Color.parseColor("#E2E8F0"));
        btnRefresh.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        btnRefresh.setBackground(roundRect("#1E293B", "#334155", 14));
        btnRefresh.setPadding(dp(16), dp(12), dp(16), dp(12));
        btnRefresh.setOnClickListener(v -> refreshStatus());
        addButtonWithMargin(root, btnRefresh, 0);

        scroll.addView(root);
        setContentView(scroll);
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshStatus();
    }

    private void refreshStatus() {
        EXEC.execute(() -> {
            BoreController.State state = BoreController.queryStatus();
            mainHandler.post(() -> renderState(state));
        });
    }

    private void applyMode(String mode) {
        EXEC.execute(() -> {
            BoreController.State state = BoreController.setMode(mode);
            mainHandler.post(() -> {
                renderState(state);
                TileService.requestListeningState(
                    this, new ComponentName(this, BoreTileService.class));
            });
        });
    }

    private void renderState(BoreController.State state) {
        if (!state.hasRoot) {
            badgeView.setText("Root Access Required");
            badgeView.setTextColor(Color.parseColor("#F87171"));
            statusDetailsView.setText(
                "Grant superuser access to JustTheTip BORE in KernelSU-Next Manager, then tap Refresh.");
            highlightButtons(null);
            return;
        }
        if (!state.supported) {
            badgeView.setText("BORE Not Detected in Running Kernel");
            badgeView.setTextColor(Color.parseColor("#FBBF24"));
            statusDetailsView.setText(
                "Mode file : " + state.mode + "\n" +
                "Kernel node : /proc/sys/kernel/sched_bore (missing)\n" +
                "Flash a JustTheTip kernel build with BORE v7.0.2.");
            highlightButtons(state.mode);
            return;
        }

        badgeView.setText(state.boreActive ? "BORE v7.0.2 ACTIVE" : "Stock EEVDF (BORE Idle)");
        badgeView.setTextColor(state.boreActive ? Color.parseColor("#34D399") : Color.parseColor("#38BDF8"));

        String modeLabel;
        if (BoreController.MODE_ON.equals(state.mode)) modeLabel = "Enable (forced on)";
        else if (BoreController.MODE_OFF.equals(state.mode)) modeLabel = "Disable (forced off)";
        else modeLabel = "Auto (WildBoost watcher)";

        statusDetailsView.setText(
            "Selected mode : " + modeLabel + "\n" +
            "sched_bore    : " + (state.boreActive ? "1 (ON)" : "0 (OFF)") + "\n" +
            "WildBoost     : " + (state.boosting ? "Active (gb_boosting=1)" : "Idle (gb_boosting=0)"));
        highlightButtons(state.mode);
    }

    private void highlightButtons(String activeMode) {
        styleModeButton(btnAuto, BoreController.MODE_AUTO.equals(activeMode));
        styleModeButton(btnOn, BoreController.MODE_ON.equals(activeMode));
        styleModeButton(btnOff, BoreController.MODE_OFF.equals(activeMode));
    }

    private void styleModeButton(Button btn, boolean selected) {
        if (selected) {
            btn.setBackground(roundRect("#172554", "#38BDF8", 14));
            btn.setTextColor(Color.WHITE);
        } else {
            btn.setBackground(roundRect("#131B2A", "#1E293B", 14));
            btn.setTextColor(Color.parseColor("#CBD5E1"));
        }
    }

    private Button makeModeButton(String heading, String desc, Runnable action) {
        Button b = new Button(this);
        b.setText(heading + "\n" + desc);
        b.setAllCaps(false);
        b.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        b.setPadding(dp(16), dp(14), dp(16), dp(14));
        b.setLineSpacing(dp(3), 1.0f);
        b.setOnClickListener(v -> action.run());
        return b;
    }

    private void addButtonWithMargin(LinearLayout parent, View v, int bottomMarginPx) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = bottomMarginPx;
        parent.addView(v, lp);
    }

    private void requestAddQsTile() {
        if (Build.VERSION.SDK_INT < 33) return;
        StatusBarManager sbm = getSystemService(StatusBarManager.class);
        if (sbm == null) return;
        sbm.requestAddTileService(
            new ComponentName(this, BoreTileService.class),
            getString(R.string.tile_label),
            Icon.createWithResource(this, R.drawable.ic_bore_tile),
            getMainExecutor(),
            result -> {
                String msg;
                if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED) {
                    msg = "BORE tile added to Control Center!";
                } else if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) {
                    msg = "BORE tile is already in Control Center.";
                } else {
                    msg = "You can also add BORE manually from Control Center Edit.";
                }
                Toast.makeText(this, msg, Toast.LENGTH_SHORT).show();
            }
        );
    }

    private GradientDrawable roundRect(String fillHex, String strokeHex, int radiusDp) {
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(Color.parseColor(fillHex));
        gd.setStroke(dp(1), Color.parseColor(strokeHex));
        gd.setCornerRadius(dp(radiusDp));
        return gd;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
