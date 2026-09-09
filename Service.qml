import QtQuick
import Quickshell
import Quickshell.Io

// Daily background service. Once every checkIntervalMinutes it asks
// bin/omarchy-daily-background for today's picture; the script only touches
// the network when today's file is missing, so the timer is cheap. All
// settings come from this plugin's entry in the `plugins` array of
// ~/.config/omarchy/shell.json and hot-reload with it.
Item {
  id: root

  // Injected by omarchy-shell (the service loader).
  property var shell: null

  readonly property string pluginId: "dovijoel.daily-background"
  readonly property string home: Quickshell.env("HOME")
  readonly property string themeNameFile: home + "/.local/state/omarchy/current/theme.name"

  // ------------------------------------------------------------- settings

  // The plugin's entry lives in the bar layout when the widget is in the bar.
  // The host hands third-party plugins a detached copy of the bar config on
  // `shell.barConfig` and reassigns it whenever shell.json changes, so this
  // binding follows edits made in the popup, with `omarchy bar set`, or by
  // hand. Without a widget in the bar the entry sits in the top-level
  // `plugins` array, which the host does not expose; for that case the file
  // itself is watched (fallbackEntry). Same lookup order as updateEntryInline.
  readonly property var settings: {
    var layout = shell && shell.barConfig && shell.barConfig.layout ? shell.barConfig.layout : null
    var sections = ["left", "center", "right"]
    for (var s = 0; s < sections.length; s++) {
      var arr = layout && Array.isArray(layout[sections[s]]) ? layout[sections[s]] : []
      for (var i = 0; i < arr.length; i++) {
        if (arr[i] && arr[i].id === pluginId) return arr[i]
      }
    }
    return fallbackEntry
  }

  property var fallbackEntry: ({})
  readonly property string shellConfigPath: (Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")) + "/omarchy/shell.json"

  function readFallbackEntry() {
    var found = ({})
    try {
      var config = JSON.parse(configFile.text() || "{}")
      var list = config && Array.isArray(config.plugins) ? config.plugins : []
      for (var j = 0; j < list.length; j++) {
        if (list[j] && list[j].id === pluginId) { found = list[j]; break }
      }
    } catch (e) {
      // A half-written or absent file: keep whatever we had.
      return
    }
    if (JSON.stringify(found) !== JSON.stringify(fallbackEntry)) fallbackEntry = found
  }

  FileView {
    id: configFile
    path: root.shellConfigPath
    watchChanges: true
    printErrors: false
    onLoaded: root.readFallbackEntry()
    onFileChanged: reload()
  }

  readonly property var providers: ["bing", "wikimedia", "nasa"]
  readonly property var providerLabels: ({ bing: "Bing", wikimedia: "Wikimedia Commons", nasa: "NASA APOD" })
  readonly property bool running: fetchProc.running

  // Named "provider" rather than "source": the bar reserves `source` on a
  // layout entry for the path of a custom QML module.
  readonly property string provider: String(settings.provider || "bing")
  readonly property string market: String(settings.market || "en-US")
  readonly property string resolution: String(settings.resolution || "UHD")
  readonly property int keepDays: Number(settings.keepDays !== undefined ? settings.keepDays : 14)
  readonly property int checkIntervalMinutes: Math.max(5, Number(settings.checkIntervalMinutes || 30))
  readonly property bool notify: settings.notify !== undefined ? Boolean(settings.notify) : true
  readonly property bool reapplyOnThemeChange: settings.reapplyOnThemeChange !== undefined ? Boolean(settings.reapplyOnThemeChange) : true
  readonly property bool linkIntoTheme: settings.linkIntoTheme !== undefined ? Boolean(settings.linkIntoTheme) : true
  readonly property string nasaApiKey: String(settings.nasaApiKey || "DEMO_KEY")
  readonly property bool paused: Boolean(settings.paused)

  // -------------------------------------------------------------- state

  property var current: null          // the picture on screen (last applied result)
  property var history: []            // downloaded days for this provider, newest first
  property string selectedDate: ""    // day the user chose; "" means follow today
  property var activeRequest: null    // {command, date} of the running script call
  property string lastError: ""
  property string lastCheck: ""
  property int failures: 0
  property bool ready: false           // true once the shell config is in

  // ------------------------------------------------------------ day math

  function dayString(d) {
    var y = d.getFullYear()
    var m = String(d.getMonth() + 1).padStart(2, "0")
    var day = String(d.getDate()).padStart(2, "0")
    return y + "-" + m + "-" + day
  }

  function today() { return dayString(new Date()) }

  function shiftDay(day, n) {
    var parts = String(day).split("-")
    return dayString(new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]) + n))
  }

  function daysAgo(day) {
    var parts = String(day).split("-")
    var then = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]))
    var now = new Date(); now.setHours(0, 0, 0, 0)
    return Math.round((now - then) / 86400000)
  }

  // The day before the oldest download, and whether the provider still has it.
  readonly property string olderDay: shiftDay(history.length ? history[history.length - 1].day : today(), -1)
  readonly property bool canFetchOlder: provider !== "bing" || daysAgo(olderDay) <= 7

  function scriptPath() {
    return decodeURIComponent(Qt.resolvedUrl("bin/omarchy-daily-background").toString().replace(/^file:\/\//, ""))
  }

  // The NASA key is never put in argv: for that provider the helper reads
  // it from stdin, written by fetchProc.onStarted.
  function baseArgs() {
    var args = [
      "--source", provider,
      "--market", market,
      "--resolution", resolution,
      "--keep-days", String(keepDays)
    ]
    if (provider === "nasa") args.push("--nasa-key-stdin")
    if (!linkIntoTheme) args.push("--no-link")
    return args
  }

  // One script process at a time. A request that arrives while one is
  // running is queued and started when it exits, so a theme change during a
  // slow download still gets its re-apply.
  property var queued: null

  function run(command, extra) {
    if (fetchProc.running) {
      queued = { command: command, extra: extra || [] }
      return true
    }
    extra = extra || []
    var dateIndex = extra.indexOf("--date")
    activeRequest = { command: command, date: dateIndex >= 0 ? extra[dateIndex + 1] : "", needsKey: provider === "nasa" }
    var cmd = [scriptPath(), command].concat(baseArgs()).concat(extra)
    fetchProc.command = cmd
    fetchProc.stdinEnabled = activeRequest.needsKey
    fetchProc.running = true
    return true
  }

  function runQueued() {
    if (!queued) return
    var next = queued
    queued = null
    run(next.command, next.extra)
  }

  function check(force) {
    if (paused && !force) return false
    lastCheck = new Date().toISOString()
    var extra = force ? ["--force"] : []
    // A chosen past day stays on screen until a genuinely new day arrives.
    if (selectedDate && selectedDate !== today()) extra.push("--no-apply")
    return run("fetch", extra)
  }

  function apply() {
    return run("apply", selectedDate ? ["--date", selectedDate] : [])
  }

  function selectDay(day) {
    if (!day) return false
    selectedDate = String(day)
    return run("apply", ["--date", selectedDate])
  }

  function fetchDay(day) {
    if (!day) return false
    return run("fetch", ["--date", String(day)])
  }

  function fetchOlder() {
    if (!canFetchOlder) return false
    return fetchDay(olderDay)
  }

  function loadHistory() {
    if (historyProc.running) return
    // history never talks to a provider, so it gets no key flag.
    historyProc.command = [scriptPath(), "history"].concat(baseArgs().filter(function(a) { return a !== "--nasa-key-stdin" }))
    historyProc.running = true
  }

  function statusJson() {
    return JSON.stringify({
      provider: provider,
      paused: paused,
      running: fetchProc.running,
      queued: queued ? queued.command : null,
      selectedDate: selectedDate,
      history: history.map(function(h) { return h.day }),
      lastCheck: lastCheck,
      lastError: lastError,
      failures: failures,
      current: current
    })
  }

  function setPaused(value) {
    return persist({ paused: Boolean(value) })
  }

  function setProvider(name) {
    if (providers.indexOf(name) === -1) return false
    return persist({ provider: name })
  }

  function openLink() {
    if (!current || !current.link) return
    linkProc.command = ["xdg-open", current.link]
    linkProc.running = true
  }

  function persist(patch) {
    if (!shell || typeof shell.updateEntryInline !== "function") return false
    var next = { id: pluginId }
    for (var k in settings) if (k !== "id") next[k] = settings[k]
    for (var p in patch) next[p] = patch[p]
    return shell.updateEntryInline(pluginId, next)
  }

  function sendNotification(result) {
    if (!notify || !result) return
    var title = result.title || "New background"
    var body = result.credit || ""
    var args = ["omarchy-notification-send", "--app-name", "Daily Background", "-g", "󰵂", "-t", "6000"]
    if (result.path) args.push("--image", result.path)
    args.push(title, body)
    notifyProc.command = args
    notifyProc.running = true
  }

  // ------------------------------------------------------------ processes

  Process {
    id: fetchProc
    property string output: ""
    property string errors: ""
    onStarted: if (root.activeRequest && root.activeRequest.needsKey) write(root.nasaApiKey + "\n")
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: fetchProc.output = text
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: fetchProc.errors = text
    }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        try {
          var result = JSON.parse(fetchProc.output.trim())
          var request = root.activeRequest || {}
          root.lastError = ""
          root.failures = 0
          if (result.applied) {
            root.current = result
            root.selectedDate = result.day || ""
          } else if (!root.current) {
            root.current = result
          } else if (result.fresh && request.command === "fetch" && !request.date) {
            // A new day arrived while a past day was on screen: move on to it.
            root.selectedDate = ""
            root.run("apply", ["--date", result.day])
          }
          if (result.fresh) root.sendNotification(result)
          root.loadHistory()
        } catch (e) {
          root.lastError = "unreadable output from omarchy-daily-background"
          root.failures += 1
        }
      } else {
        root.lastError = fetchProc.errors.trim() || ("exit " + exitCode)
        root.failures += 1
        console.warn("[daily-background] " + root.lastError)
        // Back off: 2, 4, 8 ... minutes, capped at the regular interval.
        var minutes = Math.min(Math.pow(2, root.failures), root.checkIntervalMinutes)
        retryTimer.interval = minutes * 60 * 1000
        retryTimer.restart()
      }
      fetchProc.output = ""
      fetchProc.errors = ""
      root.activeRequest = null
      root.runQueued()
    }
  }

  Process {
    id: historyProc
    property string output: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: historyProc.output = text
    }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        try {
          var list = JSON.parse(historyProc.output.trim() || "[]")
          root.history = Array.isArray(list) ? list : []
          for (var i = 0; i < root.history.length; i++) {
            if (root.history[i].applied) { root.selectedDate = root.history[i].day; break }
          }
        } catch (e) {
          console.warn("[daily-background] unreadable history")
        }
      }
      historyProc.output = ""
    }
  }

  Process {
    id: notifyProc
  }

  Process {
    id: linkProc
  }

  // --------------------------------------------------------------- timers

  Timer {
    id: checkTimer
    interval: root.checkIntervalMinutes * 60 * 1000
    repeat: true
    running: root.ready && !root.paused
    onTriggered: root.check(false)
  }

  // Give the network a moment after login before the first fetch.
  Timer {
    id: startTimer
    interval: 8000
    onTriggered: root.check(false)
  }

  Timer {
    id: retryTimer
    onTriggered: root.check(false)
  }

  // omarchy-theme-set writes theme.name before it swaps the background in, and
  // the transition takes a couple of seconds; wait it out, then put ours back.
  Timer {
    id: themeReapplyTimer
    interval: 4000
    onTriggered: if (root.reapplyOnThemeChange && !root.paused && root.current) root.apply()
  }

  FileView {
    id: themeWatcher
    path: root.themeNameFile
    watchChanges: true
    printErrors: false
    onFileChanged: themeReapplyTimer.restart()
  }

  // Switching provider in shell.json should fetch straight away, not at the
  // next tick.
  onProviderChanged: if (ready) { selectedDate = ""; history = []; check(false) }
  onPausedChanged: if (ready && !paused) check(false)

  Component.onCompleted: {
    ready = true
    loadHistory()
    startTimer.start()
  }

  // ------------------------------------------------------------------ IPC
  //
  //   omarchy-shell daily-background status
  //   omarchy-shell daily-background refresh     force a fresh download
  //   omarchy-shell daily-background apply       re-apply the current picture
  //   omarchy-shell daily-background pause | resume | toggle
  //   omarchy-shell daily-background provider nasa
  //   omarchy-shell daily-background select 2026-09-01   show a downloaded day
  //   omarchy-shell daily-background day 2026-09-01      download and show a day
  //   omarchy-shell daily-background older               one day before the oldest download
  //   omarchy-shell daily-background today               back to today's picture

  IpcHandler {
    target: "daily-background"

    function status(): string {
      return root.statusJson()
    }

    function refresh(): string {
      root.check(true)
      return "fetching"
    }

    function apply(): string {
      root.apply()
      return "applying"
    }

    function pause(): string {
      root.setPaused(true)
      return "paused"
    }

    function resume(): string {
      root.setPaused(false)
      return "resumed"
    }

    function toggle(): string {
      var next = !root.paused
      root.setPaused(next)
      return next ? "paused" : "resumed"
    }

    function provider(name: string): string {
      if (!root.setProvider(name)) return "unknown provider: " + name + " (" + root.providers.join(", ") + ")"
      return "provider set to " + name
    }

    // Alias kept for muscle memory; `source` is not a settings key.
    function source(name: string): string {
      return provider(name)
    }

    function open(): string {
      root.openLink()
      return "opening"
    }

    function select(day: string): string {
      for (var i = 0; i < root.history.length; i++) {
        if (root.history[i].day === day) { root.selectDay(day); return "showing " + day }
      }
      return "not downloaded: " + day + " (use `day " + day + "` to fetch it)"
    }

    function day(day: string): string {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return "expected YYYY-MM-DD"
      root.fetchDay(day)
      return "fetching " + day
    }

    function older(): string {
      if (!root.canFetchOlder) return "Bing does not keep " + root.olderDay
      root.fetchOlder()
      return "fetching " + root.olderDay
    }

    function today(): string {
      root.selectedDate = ""
      root.check(true)
      return "back to today"
    }

    function history(): string {
      return JSON.stringify(root.history.map(function(h) { return { day: h.day, title: h.title, applied: h.applied } }))
    }
  }
}
