package app.velaria.velaria;

import android.content.Context;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.InputStream;
import org.junit.Test;
import static org.junit.Assert.*;

public class NativePlatformTest {
    @Test
    public void failedCrashWriteStillDelegatesExactlyOnce() {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        Thread current = Thread.currentThread();
        Throwable original = new IllegalStateException();
        int[] calls = {0};
        // A directory cannot be opened as a regular log file.
        new CrashLogHandler(context.getCacheDir(), (thread, error) -> {
            assertSame(current, thread);
            assertSame(original, error);
            calls[0]++;
        }).uncaughtException(current, original);
        assertEquals(1, calls[0]);
    }

    @Test
    public void unavailableForegroundServiceSkipsWakeLock() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            // An unattached service has no notification or power manager.
            VelariaKeepAliveService service = new VelariaKeepAliveService();
            service.onCreate();
            assertEquals(android.app.Service.START_NOT_STICKY, service.onStartCommand(null, 0, 1));
            service.onDestroy();
        });
    }

    @Test
    public void declaresNotificationPermission() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        String[] permissions = context.getPackageManager().getPackageInfo(
            context.getPackageName(), android.content.pm.PackageManager.GET_PERMISSIONS
        ).requestedPermissions;
        assertTrue(java.util.Arrays.asList(permissions).contains("android.permission.POST_NOTIFICATIONS"));
    }

    @Test
    public void vaultEncryptsAndRecoversAfterMissingReference() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        NativeVault.INSTANCE.initialize(context);
        java.lang.reflect.Method initialize = NativeVault.class.getDeclaredMethod("initializeNative");
        initialize.setAccessible(true);
        assertEquals(Boolean.TRUE, initialize.invoke(null));
        String reference = "android-test-credential";
        String synthetic = "synthetic-keystore-value-中文🙂";
        try {
            NativeVault.getSecret("android-test-missing");
            fail("Missing credential must fail");
        } catch (Exception expected) {
            // The next call must still work on this process/thread.
        }
        NativeVault.putSecret(reference, synthetic);
        assertEquals(synthetic, NativeVault.getSecret(reference));
        String stored = context.getSharedPreferences("model-secrets", Context.MODE_PRIVATE)
            .getString(reference, "");
        assertFalse(stored.contains(synthetic));
        assertTrue(stored.contains(":"));
        context.getSharedPreferences("model-secrets", Context.MODE_PRIVATE)
            .edit().remove(reference).commit();
    }

    @Test
    public void publicSamplesAreReadableFromApk() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        String directory = "velaria/samples";
        String[] names = context.getAssets().list(directory);
        assertNotNull(names);
        assertEquals(2, names.length);
        for (String name : names) {
            assertTrue(name.endsWith(".json"));
            try (InputStream input = context.getAssets().open(directory + "/" + name)) {
                assertEquals('{', input.read());
            }
        }
    }
}
