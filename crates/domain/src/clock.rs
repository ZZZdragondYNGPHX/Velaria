use super::*;
use chrono::{Days, NaiveDate};

impl WorldClockState {
    fn minutes(&self, elapsed: i64) -> i64 {
        elapsed.saturating_add(i64::from(self.calendar.hour) * 60 + i64::from(self.calendar.minute))
    }
    pub fn display(&self) -> Option<String> {
        let c = &self.calendar;
        if c.hour >= 24 || c.minute >= 60 || self.elapsed_minutes < 0 {
            return None;
        }
        let time = self.minutes(self.elapsed_minutes);
        let days = (time / 1440) as u64;
        let date = match c.mode {
            CalendarMode::Relative => format!("第 {} 天", u64::from(c.day.max(1)) + days),
            CalendarMode::Custom => {
                let months = &c.month_lengths;
                let start = c.month.checked_sub(1)? as usize;
                if months.contains(&0) || !(1..=*months.get(start)?).contains(&c.day) {
                    return None;
                }
                let year_days: u64 = months.iter().copied().map(u64::from).sum();
                let at = months[..start].iter().copied().map(u64::from).sum::<u64>()
                    + u64::from(c.day - 1)
                    + days;
                let year = i64::from(c.year) + (at / year_days) as i64;
                let mut day = at % year_days;
                let mut month = 0;
                while day >= u64::from(months[month]) {
                    day -= u64::from(months[month]);
                    month += 1;
                }
                format!(
                    "{}{year}年{:02}月{:02}日",
                    c.era_name.as_deref().unwrap_or_default(),
                    month + 1,
                    day + 1
                )
            }
            CalendarMode::Gregorian => {
                let date = NaiveDate::from_ymd_opt(c.year, c.month, c.day)?
                    .checked_add_days(Days::new(days))?;
                format!(
                    "{}{}",
                    c.era_name.as_deref().unwrap_or_default(),
                    date.format("%Y年%m月%d日")
                )
            }
        };
        Some(format!("{date} {:02}:{:02}", time / 60 % 24, time % 60))
    }
    pub fn relative(&self, at: i64) -> String {
        let diff = self.elapsed_minutes.saturating_sub(at);
        let t = self.minutes(at);
        let days = self.minutes(self.elapsed_minutes) / 1440 - t / 1440;
        let part = match t / 60 % 24 {
            0..=5 => "凌晨",
            6..=10 => "上午",
            11..=13 => "正午",
            14..=16 => "下午",
            17..=19 => "傍晚",
            _ => "夜间",
        };
        match days {
            0 if (0..5).contains(&diff) => "刚刚".into(),
            0 if diff > 0 => format!("{diff} 分钟前"),
            0 if t / 60 % 24 >= 19 => "今夜".into(),
            0 => format!("今日{part}"),
            1 => format!("昨日{part}"),
            -1 => format!("明日{part}"),
            n if n > 1 => format!("已过去 {n} 天"),
            n => format!("{} 天后", -n),
        }
    }
    pub fn deadline(&self, at: i64) -> String {
        if at < self.elapsed_minutes {
            format!("已逾期 {} 分钟", self.elapsed_minutes.saturating_sub(at))
        } else if at == self.elapsed_minutes {
            "现在到期".into()
        } else {
            format!("约定{}到期", self.relative(at))
        }
    }
}
#[test]
fn calendar_rollover() {
    let mut c = WorldClockState {
        calendar: CalendarConfig {
            hour: 18,
            ..Default::default()
        },
        elapsed_minutes: 480,
    };
    assert_eq!(c.display().unwrap(), "第 2 天 02:00");
    assert_eq!(c.relative(0), "昨日傍晚");
    assert_eq!(c.relative(480), "刚刚");
    assert_eq!(c.deadline(26 * 60), "约定今夜到期");
    c.calendar = CalendarConfig {
        mode: CalendarMode::Gregorian,
        year: 2024,
        month: 2,
        day: 28,
        hour: 18,
        era_name: Some("星历".into()),
        ..Default::default()
    };
    assert_eq!(c.display().unwrap(), "星历2024年02月29日 02:00");
    c.elapsed_minutes = 4320;
    assert_eq!(c.relative(0), "已过去 3 天");
}

/// Relative durations for the historian. Unknown hints never advance the clock.
pub fn elapsed_hint(hint: &str) -> i64 {
    let hint = hint.trim().trim_end_matches('后');
    if matches!(hint, "次日" | "翌日" | "第二天" | "隔天") {
        return 1440;
    }
    for (unit, scale) in [
        ("分钟", 1),
        ("小时", 60),
        ("时辰", 120),
        ("天", 1440),
        ("日", 1440),
        ("周", 10080),
    ] {
        if let Some(n) = hint.strip_suffix(unit) {
            let n = n.trim().trim_end_matches('个');
            if n == "半" {
                return scale / 2;
            }
            let digit = |s: &str| match s {
                "两" => Some(2),
                _ => "零一二三四五六七八九"
                    .chars()
                    .position(|ch| s.starts_with(ch) && s.chars().count() == 1)
                    .map(|x| x as i64),
            };
            let amount = n
                .parse::<i64>()
                .ok()
                .or_else(|| digit(n))
                .or_else(|| {
                    let (a, b) = n.split_once('十')?;
                    let tens = if a.is_empty() { 1 } else { digit(a)? };
                    let ones = if b.is_empty() { 0 } else { digit(b)? };
                    Some(tens * 10 + ones)
                })
                .unwrap_or_default();
            return amount.saturating_mul(scale);
        }
    }
    hint.parse().unwrap_or_default()
}

#[test]
fn custom_calendar_and_elapsed_hints() {
    let c = WorldClockState {
        calendar: CalendarConfig {
            mode: CalendarMode::Custom,
            month_lengths: vec![28, 35],
            month: 2,
            day: 35,
            hour: 23,
            ..Default::default()
        },
        elapsed_minutes: elapsed_hint("两小时后"),
    };
    assert_eq!(c.display().unwrap(), "2年01月01日 01:00");
    assert_eq!(elapsed_hint("十五分钟"), 15);
    assert_eq!(elapsed_hint("半个小时"), 30);
    assert_eq!(elapsed_hint("很久以后"), 0);
}
