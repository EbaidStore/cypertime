namespace CyberCafe.Api.Services;

/// <summary>
/// Detects a console that has slipped out of the shop's control. Pure function (no DB), so every rule is unit-tested;
/// MonitorWorker opens an alarm when a rule starts firing and resolves it automatically once it clears.
/// </summary>
public static class ControlWatch
{
    public const string ControlLost = "control_lost";        // paired console stopped answering while idle (rebooted / payload killed)
    public const string StateMismatch = "state_mismatch";    // session open in the shop but the console timer is not running
    public const string OvertimePlay = "overtime_play";      // time is up but the console still reports play
    public const string LockUnconfirmed = "lock_unconfirmed"; // no session, yet the controller input reports unlocked

    public static readonly string[] Types = { ControlLost, StateMismatch, OvertimePlay, LockUnconfirmed };

    public const int ControlLostAfter = 120;   // seconds without heartbeat while idle
    public const int MismatchGrace = 10;       // seconds after start before a non-running console counts
    public const int OvertimeGrace = 60;       // seconds after the planned end

    public record Issue(string Type, string Message);

    public static List<Issue> Evaluate(Device d, Session? open, long now)
    {
        var issues = new List<Issue>();
        if (d.IsVirtual || d.PairedAt == null || !d.HeartbeatsEnabled) return issues;

        var lastBeat = Api.LanRelayApi.LastContact(d) ?? d.PairedAt.Value;
        var silent = now - lastBeat;
        var online = silent <= 45;

        if (open == null && silent >= ControlLostAfter)
            issues.Add(new(ControlLost,
                $"الجهاز خرج برا التحكم: مفيش رد من البايلود من {Minutes(silent)}. ممكن يكون اتعمله ريستارت ويتلعب عليه من غير حساب. أعد تشغيل البايلود من «ربط تلقائي»."));

        if (open != null && online)
        {
            if (!Api.LanRelayApi.IsRelay(d) && d.InputLockState != "plugin-ftp" && open.State == "running" && SessionCalc.Remaining(open, now) > 0 &&
                now - open.StartedAt >= MismatchGrace && d.ConsoleState is "idle")
                issues.Add(new(StateMismatch,
                    "الجلسة مفتوحة في السيستم لكن تايمر الجهاز واقف. الوقت مش متحكم فيه على الشاشة. اقفل وافتح الجلسة أو أعد الربط."));

            var plannedEnd = open.StartedAt + open.PlannedMinutes * 60L + open.PausedSeconds;
            if (!Api.LanRelayApi.IsRelay(d) && !open.OpenTime && SessionCalc.Remaining(open, now) == 0 && now - plannedEnd >= OvertimeGrace &&
                d.ConsoleState == "running")
                issues.Add(new(OvertimePlay,
                    $"الوقت خلص من {Minutes(now - plannedEnd)} والجهاز لسه بيبلّغ إنه شغال. حصّل الحساب أو اقفل الجلسة."));
        }

        if (open == null && online && InputLockReport.Fresh(d, now) == "unlocked")
            issues.Add(new(LockUnconfirmed,
                "مفيش جلسة لكن الدراع مش مقفول على الجهاز. ممكن حد يلعب من غير حساب."));

        return issues;
    }

    static string Minutes(long seconds) => seconds < 120 ? $"{seconds} ثانية" : $"{seconds / 60} دقيقة";
}
