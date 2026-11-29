///|
/// Progress bar styled after upstream `taze` (`dep ████████░░░░ 3/8 name`).
priv struct ProgressBar {
  enabled : Bool
  mut label : String
  mut total : Int32
  mut current : Int32
  mut stopped : Bool
  style : Style
  cols_override : Int32?
  lock : @async.Mutex
}

///|
fn progress_bar(
  total : Int32,
  enabled : Bool,
  color~ : Bool = true,
  cols~ : Int32? = None,
) -> Ref[ProgressBar] {
  Ref({
    enabled,
    label: "dep",
    total: if total < 0 {
      0
    } else {
      total
    },
    current: 0,
    stopped: false,
    style: Style::new(color),
    cols_override: cols,
    lock: @async.Mutex(),
  })
}

///|
fn progress_bar_cols(bar : ProgressBar) -> Int32 {
  let cols = match bar.cols_override {
    Some(value) => value
    None => @clack_term.default_terminal().size().0
  }
  if cols > 0 {
    cols
  } else {
    80
  }
}

///|
fn sanitize_and_truncate(text : String, max_len : Int32) -> String {
  if max_len <= 0 || text.is_empty() {
    return ""
  }
  let chars : Array[Char] = []
  for ch in text {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7f {
      chars.push(' ')
    } else {
      chars.push(ch)
    }
  }
  if chars.length() <= max_len {
    let buf = StringBuilder(capacity=chars.length())
    for ch in chars {
      buf.write_char(ch)
    }
    return buf.to_string()
  }
  if max_len <= 3 {
    let buf = StringBuilder(capacity=max_len)
    for i in 0..<max_len {
      buf.write_char(chars[i])
    }
    return buf.to_string()
  }
  let keep = max_len - 3
  let buf = StringBuilder(capacity=max_len)
  for i in 0..<keep {
    buf.write_char(chars[i])
  }
  buf.write_string("...")
  buf.to_string()
}

///|
fn progress_bar_render(bar : ProgressBar, name : String) -> String {
  let cols = progress_bar_cols(bar)
  // Leave 1 column margin so terminals never trigger deferred/auto wrap on the last column.
  let max_cols = if cols > 1 { cols - 1 } else { 1 }
  let total = if bar.total > 0 { bar.total } else { 1 }
  let current = if bar.current > bar.total { bar.total } else { bar.current }
  let counter = "\{current}/\{bar.total}"
  let label_len = visual_length(bar.label)
  let counter_len = counter.length()
  let fixed_with_bar = label_len + 1 + 1 + counter_len
  let mut bar_width = 32
  if fixed_with_bar + bar_width > max_cols {
    bar_width = max_cols - fixed_with_bar
    if bar_width < 4 {
      bar_width = 0
    }
  } else if !name.is_empty() && max_cols - (fixed_with_bar + bar_width) < 16 {
    let shrunk = max_cols - fixed_with_bar - 16
    bar_width = if shrunk >= 16 { shrunk } else { 16 }
    if fixed_with_bar + bar_width > max_cols {
      bar_width = max_cols - fixed_with_bar
      if bar_width < 4 {
        bar_width = 0
      }
    }
  }
  let label = bar.style.green(bar.label)
  let (body, used_cols) = if bar_width > 0 {
    let filled = current * bar_width / total
    let empty = bar_width - filled
    let completed = Array::make(filled, "█").join("")
    let remaining = Array::make(empty, "░").join("")
    ("\{label} \{completed}\{remaining} \{counter}", fixed_with_bar + bar_width)
  } else {
    ("\{label} \{counter}", label_len + 1 + counter_len)
  }
  let name_budget = max_cols - used_cols - 1
  let suffix = if !name.is_empty() && name_budget >= 4 {
    let clipped = sanitize_and_truncate(name, name_budget)
    if clipped.is_empty() {
      ""
    } else {
      " " + bar.style.gray(clipped)
    }
  } else {
    ""
  }
  // Wrap in DECAWM off/on (`\x1b[?7l` / `\x1b[?7h`) as a hard safeguard against
  // soft-wrapping even on CJK terminals where block glyphs render 2 cells wide.
  "\r\u001b[2K\u001b[?7l\{body}\{suffix}\u001b[?7h"
}

///|
async fn write_terminal_raw(text : String) -> Unit noraise {
  @stdio.stdout.write(@utf8.encode(text)) catch {
    _ => ()
  }
}

///|
async fn progress_bar_start(bar : Ref[ProgressBar]) -> Unit noraise {
  bar.val.lock.acquire()
  defer bar.val.lock.release()
  if bar.val.enabled && !bar.val.stopped {
    write_terminal_raw("\u001b[?25l" + progress_bar_render(bar.val, ""))
  }
}

///|
async fn progress_bar_set_phase(
  bar : Ref[ProgressBar],
  label : String,
  total : Int32,
) -> Unit noraise {
  bar.val.lock.acquire()
  defer bar.val.lock.release()
  bar.val.label = label
  bar.val.total = if total < 0 { 0 } else { total }
  bar.val.current = 0
  if bar.val.enabled && !bar.val.stopped {
    write_terminal_raw(progress_bar_render(bar.val, ""))
  }
}

///|
async fn progress_bar_update(
  bar : Ref[ProgressBar],
  name : String,
) -> Unit noraise {
  bar.val.lock.acquire()
  defer bar.val.lock.release()
  if bar.val.current < bar.val.total {
    bar.val.current += 1
  }
  if bar.val.enabled && !bar.val.stopped {
    write_terminal_raw(progress_bar_render(bar.val, name))
  }
}

///|
async fn progress_bar_stop(bar : Ref[ProgressBar]) -> Unit noraise {
  bar.val.lock.acquire()
  defer bar.val.lock.release()
  if !bar.val.stopped {
    bar.val.stopped = true
    if bar.val.enabled {
      write_terminal_raw("\r\u001b[2K\u001b[?7h\u001b[?25h")
    }
  }
}
