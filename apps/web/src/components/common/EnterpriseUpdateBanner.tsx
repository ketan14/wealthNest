import { useEffect, useState } from 'react';
import { Download, Sparkles, X } from 'lucide-react';
import { UpdateCheckResult, checkForEnterpriseApkUpdate } from '@/lib/capacitor/app-update-checker';

/**
 * Displays a non-intrusive update banner on Enterprise Android APK installs
 * when a newer version is published in version.json.
 */
export function EnterpriseUpdateBanner() {
  const [updateInfo, setUpdateInfo] = useState<UpdateCheckResult | null>(null);
  const [dismissed, setDismissed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    void checkForEnterpriseApkUpdate().then((result) => {
      if (!cancelled && result?.hasUpdate) {
        setUpdateInfo(result);
      }
    });
    return () => {
      cancelled = true;
    };
  }, []);

  if (!updateInfo || !updateInfo.hasUpdate || (dismissed && !updateInfo.isMandatory)) {
    return null;
  }

  return (
    <div
      role="status"
      className="fixed bottom-4 left-4 right-4 z-[90] mx-auto max-w-md rounded-xl border border-indigo-500/40 bg-slate-950/95 p-3.5 text-white shadow-2xl backdrop-blur-md"
    >
      <div className="flex items-start justify-between gap-3">
        <div className="space-y-1">
          <p className="text-xs font-semibold flex items-center gap-1.5 text-indigo-300">
            <Sparkles className="w-3.5 h-3.5" />
            WealthNest v{updateInfo.latestVersion} Available
          </p>
          <p className="text-[11px] text-slate-300">
            {updateInfo.releaseNotes ||
              `You are running v${updateInfo.currentVersion}. Download the latest enterprise APK.`}
          </p>
        </div>
        {!updateInfo.isMandatory && (
          <button
            type="button"
            onClick={() => setDismissed(true)}
            aria-label="Dismiss update notification"
            className="text-slate-400 hover:text-white p-1"
          >
            <X className="w-4 h-4" />
          </button>
        )}
      </div>
      <div className="mt-2.5 flex justify-end">
        <a
          href={updateInfo.downloadUrl}
          target="_blank"
          rel="noopener noreferrer"
          className="inline-flex items-center gap-1.5 rounded-lg bg-indigo-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-indigo-500 transition-colors"
        >
          <Download className="w-3.5 h-3.5" />
          Download APK
        </a>
      </div>
    </div>
  );
}
