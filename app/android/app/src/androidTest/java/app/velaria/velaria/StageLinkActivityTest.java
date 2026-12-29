package app.velaria.velaria;

import android.content.Intent;
import android.net.Uri;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.rule.ActivityTestRule;
import dev.flutter.plugins.integration_test.FlutterTestRunner;
import org.junit.Rule;
import org.junit.runner.RunWith;

@RunWith(FlutterTestRunner.class)
public class StageLinkActivityTest {
    @Rule
    public ActivityTestRule<MainActivity> rule =
        new ActivityTestRule<MainActivity>(MainActivity.class, true, false) {
            @Override
            protected Intent getActivityIntent() {
                Intent intent = new Intent(
                    InstrumentationRegistry.getInstrumentation().getTargetContext(),
                    MainActivity.class);
                String link = InstrumentationRegistry.getArguments().getString("stageLink");
                if (link != null) {
                    intent.setAction(Intent.ACTION_VIEW);
                    intent.setData(Uri.parse(link));
                }
                return intent;
            }
        };
}
