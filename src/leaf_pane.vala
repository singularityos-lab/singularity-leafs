using Sit;
using Vte;
using Singularity;
using Singularity.Widgets;
using GLib;
using Gee;

namespace Singularity.Apps {

    private class LeafDragPayload : Object {
        public string id;

        public LeafDragPayload (string id) {
            this.id = id;
        }
    }

    public class LeafPane : Box {
        public Vte.Terminal terminal;
        private Singularity.Widgets.HoverControls hover_controls;
        public  string      pane_id;
        public  Sit.Button  ssh_btn;
        public  Sit.Button  bloom_btn;
        public  Sit.Button  menu_btn;
        public int shell_pid = 0;
        private HostShellGate? host_gate = null;
        public string? ssh_host = null;

        private string _state_dir;
        private string _history_path;
        private string _snapshot_path;
        private string _command_state_path;
        private uint _snapshot_source = 0;
        private bool _closing = false;
        private bool _direct_command = false;
        private string? _moved_line = null;
        private bool _moved_paused = false;
        private int64 _last_output = 0;

        private const int MOVE_MS = 4000;
        private const int QUIET_MS = 150;
        private const int SNAPSHOT_MAX_LINES = 200;
        private const int SNAPSHOT_MAX_CHARS = 65536;
        private const string SNAPSHOT_SEPARATOR = "------------------------------------------------";

        // Kept alive to prevent Vala from freeing popovers while GTK still uses them.
        private Singularity.Widgets.ContextMenu? _add_menu   = null;
        private Singularity.Widgets.ContextMenu? _close_menu = null;

        private GLib.Settings _settings;
        private Sit.DrawingArea _tile_drop_overlay;
        private Sit.DrawingArea _pause_overlay;
        private Sit.Button _pause_btn;
        public bool paused { get; private set; default = false; }

        private const int PAUSE_BUTTON_SIZE = 72;
        private Singularity.TileZone _tile_drop_zone = Singularity.TileZone.CENTER;

        public signal void close_requested     (LeafPane pane);
        public signal void add_requested       (LeafPane pane);
        public signal void tab_requested       (LeafPane pane);
        public signal void flower_requested    ();    
        public signal void detach_requested    (LeafPane pane); 
        public signal void settings_requested  ();
        public signal void close_all_requested ();
        public signal void pause_all_requested (bool pause);
        public signal void tile_drop_requested  (string source_id, LeafPane target,
                                                 Singularity.TileZone zone);
        public signal void state_changed        ();

        public LeafPane (GLib.Settings settings, string? cwd = null, string? id = null,
                         string[]? spawn_cmd = null, Variant? moved = null) {
            Object (orientation: Orientation.VERTICAL, spacing: 0);
            hexpand = true;
            vexpand = true;
            pane_id   = id ?? GLib.Uuid.string_random ();
            _settings = settings;
            _direct_command = spawn_cmd != null;

            _state_dir = GLib.Path.build_filename (
                GLib.Environment.get_user_data_dir (), "singularity", "leafs");
            _history_path = GLib.Path.build_filename (
                _state_dir, "history-%s.hist".printf (pane_id));
            _snapshot_path = GLib.Path.build_filename (
                _state_dir, "snapshot-%s.txt".printf (pane_id));
            _command_state_path = GLib.Path.build_filename (
                _state_dir, "command-%s.state".printf (pane_id));
            ensure_state_dir ();
            if (moved != null) restore_moved_files (moved);

            terminal = new LeafTerminal ();
            terminal.hexpand = true;
            terminal.vexpand = true;
            _apply_settings (settings);

            string shell = resolve_login_shell ();
            string[] envv = build_shell_environment ();
            string[] argv;
            if (spawn_cmd != null)
                argv = spawn_cmd;
            else if (host_shell_mode)
                argv = host_shell_argv ();
            else
                argv = shell_argv (shell);

            if (moved != null) show_moved_context (moved);
            else show_previous_context ();

            string start_dir = cwd ?? GLib.Environment.get_home_dir ();
            if (spawn_cmd == null && host_shell_mode && HostShellGate.needed ()) {
                host_gate = new HostShellGate (terminal);
                host_gate.accepted.connect (() => {
                    host_gate = null;
                    start_child (start_dir, argv, envv);
                });
                host_gate.refused.connect (() => {
                    host_gate = null;
                    if (!_closing) close_requested (this);
                });
                host_gate.run ();
            } else {
                start_child (start_dir, argv, envv);
            }

            // When the shell exits (e.g. the `exit` command), close this pane
            // instead of leaving a dead terminal hanging.
            terminal.child_exited.connect ((status) => {
                if (!_closing)
                    close_requested (this);
            });
            terminal.contents_changed.connect (queue_snapshot);
            terminal.contents_changed.connect (() => _last_output = GLib.get_monotonic_time ());
            terminal.current_directory_uri_changed.connect (() => state_changed ());

            if (spawn_cmd != null && spawn_cmd.length > 0 &&
                (spawn_cmd[0] == "ssh" || spawn_cmd[0].has_suffix ("/ssh") ||
                 spawn_cmd[0] == "mosh" || spawn_cmd[0].has_suffix ("/mosh"))) {
                for (int i = spawn_cmd.length - 1; i >= 1; i--) {
                    string a = spawn_cmd[i];
                    if (a.length == 0 || a.has_prefix ("-")) continue;
                    int at = a.index_of ("@");
                    ssh_host = at >= 0 ? a.substring (at + 1) : a;
                    break;
                }
            }

            hover_controls = new Singularity.Widgets.HoverControls ();
            hover_controls.add_css_class ("singularity-hover-on-content");
            hover_controls.hexpand = true;
            hover_controls.vexpand = true;
            hover_controls.set_content (terminal);

            // Drag grip for window moving
            var grip_btn = new Button ();
            grip_btn.add_css_class ("flat");
            grip_btn.set_size_request (28, 28);
            grip_btn.tooltip_text = _("Drag Window");
            var grip_icon = new Sit.Image.from_icon_name ("list-drag-handle-symbolic");
            grip_icon.pixel_size = 14;
            grip_btn.set_child (grip_icon);

            var grip_drag = new Sit.GestureDrag ();
            grip_drag.drag_begin.connect ((x, y) => {
                var win = (Sit.Window) get_native ();
                if (win != null) {
                    var surface = win.get_surface ();
                    if (surface is Sit.Toplevel) {
                        ((Sit.Toplevel) surface).begin_move (
                            grip_drag.get_device (),
                            1,
                            x, y,
                            Sit.CURRENT_TIME);
                    }
                }
            });
            grip_btn.add_controller (grip_drag);
            hover_controls.add_control (grip_btn);

            var tile_drag_btn = new Button ();
            tile_drag_btn.add_css_class ("flat");
            tile_drag_btn.add_css_class ("leaf-tile-drag-handle");
            tile_drag_btn.set_size_request (28, 28);
            tile_drag_btn.tooltip_text = _("Move Tile");
            var tile_drag_icon = new Sit.Image.from_icon_name (
                "leaf-tile-drag-symbolic");
            tile_drag_icon.pixel_size = 14;
            tile_drag_btn.set_child (tile_drag_icon);

            var tile_drag = new Sit.DragSource ();
            tile_drag.set_actions (Sit.DragAction.MOVE);
            tile_drag.prepare.connect ((x, y) => {
                return new Sit.ContentProvider.for_value (
                    new LeafDragPayload (pane_id));
            });
            tile_drag.drag_begin.connect ((drag) => {
                var paintable = new Sit.WidgetPaintable (tile_drag_btn);
                tile_drag.set_icon (paintable,
                    tile_drag_btn.get_width () / 2,
                    tile_drag_btn.get_height () / 2);
                tile_drag_btn.add_css_class ("dragging");
            });
            tile_drag.drag_end.connect ((drag, delete_data) => {
                tile_drag_btn.remove_css_class ("dragging");
            });
            tile_drag_btn.add_controller (tile_drag);
            hover_controls.add_control (tile_drag_btn);

            var add_btn = new Button.from_icon_name ("list-add-symbolic");
            add_btn.tooltip_text = _("New leaf / tab");
            add_btn.clicked.connect (() => {
                _add_menu = new Singularity.Widgets.ContextMenu (add_btn);
                Sit.Rectangle rect = { 0, 0, 1, 1 };
                _add_menu.set_pointing_to (rect);
                _add_menu.add_item ("New Leaf",    "list-add-symbolic",    () => add_requested (this));
                _add_menu.add_item ("New Tab",     "tab-new-symbolic",     () => tab_requested (this));
                _add_menu.add_item ("New Flower",  "window-new-symbolic",  () => flower_requested ());
                _add_menu.add_separator ();
                _add_menu.add_item ("Detach Leaf to Flower", "window-restore-symbolic",
                    () => detach_requested (this));
                _add_menu.closed.connect (() => { _add_menu.unparent (); _add_menu = null; });
                _add_menu.popup ();
            });
            hover_controls.add_control (add_btn);

            ssh_btn = new Button.from_icon_name ("network-server-symbolic");
            ssh_btn.tooltip_text = _("SSH Sessions");
            hover_controls.add_control (ssh_btn);

            bloom_btn = new Button.from_icon_name ("window-restore-symbolic");
            bloom_btn.tooltip_text = _("Blooms");
            hover_controls.add_control (bloom_btn);

            menu_btn = new Button.from_icon_name ("open-menu-symbolic");
            menu_btn.tooltip_text = _("App Menu");
            menu_btn.visible = false;
            hover_controls.add_control (menu_btn);

            _pause_btn = new Button.from_icon_name ("media-playback-pause-symbolic");
            _pause_btn.tooltip_text = _("Pause Leaf");
            _pause_btn.clicked.connect (() => pause (!paused));
            hover_controls.add_control (_pause_btn);

            var settings_btn = new Button.from_icon_name ("emblem-system-symbolic");
            settings_btn.tooltip_text = _("Settings");
            settings_btn.clicked.connect (() => settings_requested ());
            hover_controls.add_control (settings_btn);

            var close_btn = new Button.from_icon_name ("window-close-symbolic");
            close_btn.tooltip_text = _("Close");
            close_btn.clicked.connect (() => {
                _close_menu = new Singularity.Widgets.ContextMenu (close_btn);
                Sit.Rectangle rect = { 0, 0, 1, 1 };
                _close_menu.set_pointing_to (rect);
                _close_menu.add_item ("Close Leaf", "window-close-symbolic", () => close_requested (this));
                _close_menu.add_separator ();
                _close_menu.add_item ("Close All Leafs", "application-exit-symbolic", () => close_all_requested ());
                _close_menu.closed.connect (() => { _close_menu.unparent (); _close_menu = null; });
                _close_menu.popup ();
            });
            hover_controls.add_control (close_btn);

            var tile_overlay = new Sit.Overlay ();
            tile_overlay.hexpand = true;
            tile_overlay.vexpand = true;
            tile_overlay.set_child (hover_controls);

            _tile_drop_overlay = new Sit.DrawingArea ();
            _tile_drop_overlay.hexpand = true;
            _tile_drop_overlay.vexpand = true;
            _tile_drop_overlay.can_target = false;
            _tile_drop_overlay.visible = false;
            _tile_drop_overlay.set_draw_func (draw_tile_drop_zone);
            tile_overlay.add_overlay (_tile_drop_overlay);

            _pause_overlay = new Sit.DrawingArea ();
            _pause_overlay.hexpand = true;
            _pause_overlay.vexpand = true;
            _pause_overlay.visible = false;
            _pause_overlay.set_draw_func (draw_pause_button);
            _pause_overlay.set_cursor_from_name ("pointer");
            var resume_click = new Sit.GestureClick ();
            resume_click.released.connect ((n, x, y) => {
                double cx = _pause_overlay.get_width () / 2.0;
                double cy = _pause_overlay.get_height () / 2.0;
                double r = PAUSE_BUTTON_SIZE / 2.0;
                if ((x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r)
                    pause (false);
            });
            _pause_overlay.add_controller (resume_click);
            tile_overlay.add_overlay (_pause_overlay);
            append (tile_overlay);

            var tile_target = new Sit.DropTarget (
                typeof (LeafDragPayload), Sit.DragAction.MOVE);
            tile_target.motion.connect ((x, y) => {
                _tile_drop_zone = drop_zone_at (x, y);
                _tile_drop_overlay.visible = true;
                _tile_drop_overlay.queue_draw ();
                return Sit.DragAction.MOVE;
            });
            tile_target.leave.connect (() => {
                _tile_drop_overlay.visible = false;
            });
            tile_target.drop.connect ((value, x, y) => {
                _tile_drop_overlay.visible = false;
                var payload = value.get_object () as LeafDragPayload;
                if (payload == null || payload.id == pane_id) return false;
                tile_drop_requested (payload.id, this, drop_zone_at (x, y));
                return true;
            });
            add_controller (tile_target);

            _install_context_menu (terminal);
        }

        private Singularity.TileZone drop_zone_at (double x, double y) {
            return Singularity.TileZone.at (x, y, get_width (), get_height ());
        }

        private void draw_tile_drop_zone (Sit.DrawingArea area, Cairo.Context cr,
                                           int width, int height) {
            double x = 0;
            double y = 0;
            double w = width;
            double h = height;
            switch (_tile_drop_zone) {
                case Singularity.TileZone.LEFT:
                    w /= 2;
                    break;
                case Singularity.TileZone.RIGHT:
                    x = width / 2.0;
                    w /= 2;
                    break;
                case Singularity.TileZone.TOP:
                    h /= 2;
                    break;
                case Singularity.TileZone.BOTTOM:
                    y = height / 2.0;
                    h /= 2;
                    break;
                case Singularity.TileZone.CENTER:
                    x = width * 0.2;
                    y = height * 0.2;
                    w = width * 0.6;
                    h = height * 0.6;
                    break;
            }

            Sit.RGBA accent = Sit.RGBA ();
            if (!accent.parse (
                    Singularity.Style.StyleManager.get_default ().accent_hex))
                accent.parse ("#3584e4");
            cr.rectangle (x + 3, y + 3, double.max (0, w - 6), double.max (0, h - 6));
            cr.set_source_rgba (accent.red, accent.green, accent.blue, 0.24);
            cr.fill_preserve ();
            cr.set_source_rgba (accent.red, accent.green, accent.blue, 0.9);
            cr.set_line_width (2);
            cr.stroke ();
        }

        private void draw_pause_button (Sit.DrawingArea area, Cairo.Context cr,
                                        int width, int height) {
            double r = PAUSE_BUTTON_SIZE / 2.0;
            cr.translate (width / 2.0 - r, height / 2.0 - r);
            cr.arc (r, r, r - 1, 0, 2 * Math.PI);
            cr.set_source_rgba (0.08, 0.08, 0.08, 0.72);
            cr.fill_preserve ();
            cr.set_line_width (1.5);
            cr.set_source_rgba (1, 1, 1, 0.35);
            cr.stroke ();

            double h = PAUSE_BUTTON_SIZE * 0.36;
            double w = h * 0.9;
            double x = r - w * 0.38;
            cr.move_to (x, r - h / 2);
            cr.line_to (x + w, r);
            cr.line_to (x, r + h / 2);
            cr.close_path ();
            cr.set_line_join (Cairo.LineJoin.ROUND);
            cr.set_line_width (4);
            cr.set_source_rgba (1, 1, 1, 0.95);
            cr.stroke_preserve ();
            cr.fill ();
        }

        public void pause (bool pause) {
            if (pause == paused || shell_pid <= 0 || _closing) return;
            if (!signal_session (pause ? Posix.Signal.STOP : Posix.Signal.CONT)) return;
            paused = pause;
            terminal.input_enabled = !pause;
            if (pause) terminal.add_css_class ("leafs-paused");
            else terminal.remove_css_class ("leafs-paused");
            _pause_overlay.visible = pause;
            _pause_btn.icon_name = pause ? "media-playback-start-symbolic"
                                         : "media-playback-pause-symbolic";
            _pause_btn.tooltip_text = pause ? _("Resume Leaf") : _("Pause Leaf");
            if (!pause) terminal.grab_focus ();
        }

        private bool signal_session (int sig) {
            int session = session_of (shell_pid);
            if (session <= 0) return Posix.kill (shell_pid, sig) == 0;
            bool any = false;
            try {
                var dir = GLib.Dir.open ("/proc");
                string? name;
                while ((name = dir.read_name ()) != null) {
                    int pid = int.parse (name);
                    if (pid <= 0 || session_of (pid) != session) continue;
                    if (Posix.kill (pid, sig) == 0) any = true;
                }
            } catch (Error e) {
                return Posix.kill (shell_pid, sig) == 0;
            }
            return any;
        }

        private static int session_of (int pid) {
            string stat;
            try {
                FileUtils.get_contents ("/proc/%d/stat".printf (pid), out stat);
            } catch (Error e) {
                return -1;
            }
            int end = stat.last_index_of_char (')');
            if (end < 0) return -1;
            string[] fields = stat.substring (end + 2).split (" ");
            if (fields.length < 4) return -1;
            return int.parse (fields[3]);
        }

        private void ensure_state_dir () {
            if (GLib.DirUtils.create_with_parents (_state_dir, 0700) != 0)
                warning ("LeafPane state directory: %s", _state_dir);
            Posix.chmod (_state_dir, 0700);
        }

        private string[] build_shell_environment () {
            if (!FileUtils.test (_history_path, FileTest.EXISTS))
                write_private_file (_history_path, "");
            else
                Posix.chmod (_history_path, 0600);

            string[] envv = GLib.Environ.get ();
            envv = GLib.Environ.set_variable ((owned) envv, "HISTFILE", _history_path, true);
            envv = GLib.Environ.set_variable ((owned) envv, "HISTSIZE", "10000", true);
            envv = GLib.Environ.set_variable ((owned) envv, "HISTFILESIZE", "10000", true);
            envv = GLib.Environ.set_variable (
                (owned) envv, "LEAFS_COMMAND_STATE_FILE", _command_state_path, true);
            return envv;
        }

        private string[] shell_argv (string shell) {
            if (GLib.Path.get_basename (shell) != "bash")
                return new string[] { shell };

            string rc_path = GLib.Path.build_filename (
                _state_dir, "bashrc-%s.sh".printf (pane_id));
            string rc = """
if [ -r "$HOME/.bashrc" ]; then
    . "$HOME/.bashrc"
fi

shopt -s histappend

__leafs_history_sync() {
    local status=$?
    local command=""
    if [ "${__leafs_history_ready:-0}" = 1 ]; then
        command="$(builtin history 1 2>/dev/null)"
        command="${command#"${command%%[![:space:]]*}"}"
        command="${command#* }"
        command="${command#"${command%%[![:space:]]*}"}"
    fi
    builtin history -a
    if [ "${__leafs_history_ready:-0}" = 1 ]; then
        local tmp
        tmp="${LEAFS_COMMAND_STATE_FILE}.tmp.$$"
        {
            printf '%s\n' "$status"
            printf '%s\n' "$command"
        } > "$tmp"
        chmod 600 "$tmp"
        mv -f "$tmp" "$LEAFS_COMMAND_STATE_FILE"
    else
        __leafs_history_ready=1
    fi
    return "$status"
}

case "$(declare -p PROMPT_COMMAND 2>/dev/null)" in
    "declare -a"*) PROMPT_COMMAND=(__leafs_history_sync "${PROMPT_COMMAND[@]}") ;;
    *) PROMPT_COMMAND="__leafs_history_sync${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
esac
""";
            write_private_file (rc_path, rc);
            return new string[] { shell, "--rcfile", rc_path, "-i" };
        }

        private void show_previous_context () {
            string context = "";
            try {
                FileUtils.get_contents (_snapshot_path, out context);
            } catch (Error e) {
                context = load_command_context ();
            }
            context = context.strip ();
            if (context == "")
                context = load_command_context ();
            if (context == "") return;

            context = sanitize_context (context);
            string display = context.replace ("\r", "").replace ("\n", "\r\n");
            display += "\r\n" + SNAPSHOT_SEPARATOR + "\r\n";
            terminal.feed (display.data);
        }

        public void prepare_move () throws Singularity.Migration.MigrationError {
            if (ssh_host != null)
                throw new Singularity.Migration.MigrationError.UNSUPPORTED (
                    _("Disconnect from %s before moving Leafs").printf (ssh_host));
            if (_direct_command)
                throw new Singularity.Migration.MigrationError.UNSUPPORTED (
                    _("Close the leaf running a command before moving Leafs"));
            var pty = terminal.get_pty ();
            if (pty == null || shell_pid <= 0) return;
            Posix.pid_t group = Posix.tcgetpgrp (pty.get_fd ());
            if (group > 0 && group != shell_pid) {
                string? title = terminal.get_window_title ();
                throw new Singularity.Migration.MigrationError.UNSUPPORTED (
                    _("Wait for the command in %s to finish before moving Leafs").printf (
                        title != null && title.strip () != "" ? title.strip () : _("Terminal")));
            }
        }

        public bool pristine () {
            if (ssh_host != null || _direct_command || _moved_line != null) return false;
            if (read_private_file (_history_path).strip () != "") return false;
            long column, row;
            terminal.get_cursor_position (out column, out row);
            var adjustment = terminal.get_vadjustment ();
            return row == (adjustment != null ? (long) adjustment.lower : 0);
        }

        public Variant save_move () {
            var screen = new LeafScreen (terminal);
            var d = new VariantDict ();
            d.insert_value ("cwd", new Variant.string (
                Singularity.Migration.portable_path (File.new_for_path (get_working_dir ()))));
            d.insert_value ("screen", new Variant.string (screen.before));
            d.insert_value ("line", new Variant.string (screen.line));
            d.insert_value ("history", new Variant.string (read_private_file (_history_path)));
            d.insert_value ("command", new Variant.string (read_private_file (_command_state_path)));
            d.insert_value ("paused", new Variant.boolean (paused));
            return d.end ();
        }

        public async void wait_moved () {
            if (_moved_line == null) return;
            string line = _moved_line;
            _moved_line = null;
            bool typed = false;
            long columns = terminal.get_column_count ();
            int64 deadline = GLib.get_monotonic_time () + MOVE_MS * 1000;
            while (GLib.get_monotonic_time () < deadline) {
                if (terminal.get_column_count () != columns) {
                    columns = terminal.get_column_count ();
                    _last_output = GLib.get_monotonic_time ();
                }
                string current = new LeafScreen (terminal).line;
                bool quiet = GLib.get_monotonic_time () - _last_output > QUIET_MS * 1000;
                if (quiet && terminal.get_mapped () && shell_pid > 0 && current != "") {
                    if (current == line || !line.has_prefix (current)) break;
                    if (!typed) {
                        terminal.feed_child (line.substring (current.length).data);
                        typed = true;
                        _last_output = GLib.get_monotonic_time ();
                    }
                }
                GLib.Timeout.add (40, wait_moved.callback);
                yield;
            }
            if (_moved_paused) pause (true);
        }

        private void restore_moved_files (Variant moved) {
            var d = new VariantDict (moved);
            var history = d.lookup_value ("history", VariantType.STRING);
            if (history != null) write_private_file (_history_path, history.get_string ());
            var command = d.lookup_value ("command", VariantType.STRING);
            if (command != null && command.get_string () != "")
                write_private_file (_command_state_path, command.get_string ());
        }

        private void show_moved_context (Variant moved) {
            var d = new VariantDict (moved);
            var screen = d.lookup_value ("screen", VariantType.STRING);
            if (screen != null && screen.get_string () != "")
                terminal.feed (screen.get_string ().data);
            var line = d.lookup_value ("line", VariantType.STRING);
            _moved_line = line != null ? line.get_string () : "";
            var was_paused = d.lookup_value ("paused", VariantType.BOOLEAN);
            _moved_paused = was_paused != null && was_paused.get_boolean ();
        }

        private string read_private_file (string path) {
            string contents = "";
            try {
                FileUtils.get_contents (path, out contents);
            } catch (Error e) {
                return "";
            }
            return contents;
        }

        private string sanitize_context (string context) {
            try {
                var controls = new GLib.Regex (
                    "[\\x{0000}-\\x{0008}\\x{000B}\\x{000C}\\x{000E}-\\x{001F}\\x{007F}]",
                    GLib.RegexCompileFlags.OPTIMIZE);
                return controls.replace (context, -1, 0, "");
            } catch (Error e) {
                return "";
            }
        }

        private string load_command_context () {
            try {
                string state;
                FileUtils.get_contents (_command_state_path, out state);
                int newline = state.index_of_char ('\n');
                if (newline < 0) return "";
                string status = state.substring (0, newline).strip ();
                string command = state.substring (newline + 1).strip ();
                if (command == "") return "";
                return "Last command: %s\nExit status: %s".printf (command, status);
            } catch (Error e) {
                return "";
            }
        }

        private void queue_snapshot () {
            if (_closing || _snapshot_source != 0) return;
            _snapshot_source = GLib.Timeout.add (350, () => {
                _snapshot_source = 0;
                persist_state ();
                return GLib.Source.REMOVE;
            });
        }

        public void persist_state () {
            string? text = terminal.get_text_format (Vte.Format.TEXT);
            if (text == null) return;

            bool had_previous_context = false;
            int separator = text.last_index_of (SNAPSHOT_SEPARATOR);
            if (separator >= 0) {
                had_previous_context = true;
                text = text.substring (separator + SNAPSHOT_SEPARATOR.length);
            }
            text = text.strip ();
            if (text == "") return;

            string[] lines = text.split ("\n");
            if (had_previous_context && lines.length < 2) return;
            if (!had_previous_context && lines.length < 2 && !_direct_command
                && !FileUtils.test (_command_state_path, FileTest.EXISTS)) return;

            int first = int.max (0, lines.length - SNAPSHOT_MAX_LINES);
            var saved = new StringBuilder ();
            for (int i = first; i < lines.length; i++) {
                if (saved.len > 0) saved.append_c ('\n');
                saved.append (lines[i]);
            }

            string snapshot = saved.str;
            int chars = snapshot.char_count ();
            if (chars > SNAPSHOT_MAX_CHARS) {
                int offset = snapshot.index_of_nth_char (chars - SNAPSHOT_MAX_CHARS);
                snapshot = snapshot.substring (offset);
            }
            write_private_file (_snapshot_path, snapshot);
        }

        public void prepare_close () {
            if (_closing) return;
            _closing = true;
            if (_snapshot_source != 0) {
                GLib.Source.remove (_snapshot_source);
                _snapshot_source = 0;
            }
            persist_state ();
            if (shell_pid > 0) {
                Posix.kill (shell_pid, Posix.Signal.HUP);
                if (paused) signal_session (Posix.Signal.CONT);
            }
        }

        private void write_private_file (string path, string contents) {
            string tmp = path + ".tmp";
            try {
                FileUtils.set_contents (tmp, contents);
                Posix.chmod (tmp, 0600);
                if (FileUtils.rename (tmp, path) != 0)
                    warning ("LeafPane state rename failed: %s", path);
            } catch (Error e) {
                warning ("LeafPane state write: %s", e.message);
            }
        }

        public void apply_settings (GLib.Settings settings) {
            _settings = settings;
            _apply_settings_to (terminal, settings);
        }

        // Counter for tmp filenames; doesn't need to be persisted.
        private static int _paste_counter = 0;

        /**
         * Paste from the clipboard, but if the clipboard contains an image
         * instead of text, save it to /tmp/leafs-paste-<n>.png and feed the
         * path to the terminal. This is what other "modern" terminals
         * (kitty, wezterm, ghostty, claude-code) do.
         *
         * For plain-text clipboards we just call paste_clipboard as before.
         */
        public static void smart_paste (Vte.Terminal vte) {
            var display = Sit.Display.get_default ();
            if (display == null) { vte.paste_clipboard (); return; }
            var clip = display.get_clipboard ();
            var formats = clip.get_formats ();

            // Heuristic: text takes precedence over image (covers the common
            // case of copy-pasting URLs / paths from a file manager that
            // also expose a thumbnail). Only divert to image when there's
            // NO usable text but there IS image data.
            bool has_text = formats.contain_mime_type ("text/plain")
                         || formats.contain_mime_type ("text/plain;charset=utf-8")
                         || formats.contain_mime_type ("UTF8_STRING")
                         || formats.contain_gtype (typeof (string));
            bool has_image = formats.contain_mime_type ("image/png")
                          || formats.contain_mime_type ("image/jpeg")
                          || formats.contain_mime_type ("image/bmp")
                          || formats.contain_gtype (typeof (Sit.Texture))
                          || formats.contain_gtype (typeof (Gdk.Pixbuf));

            if (!has_image || has_text) {
                vte.paste_clipboard ();
                return;
            }

            // Async-read the texture, then save + feed the path.
            clip.read_texture_async.begin (null, (obj, res) => {
                try {
                    var tex = clip.read_texture_async.end (res);
                    if (tex == null) { vte.paste_clipboard (); return; }
                    string dir = paste_dir ();
                    GLib.DirUtils.create_with_parents (dir, 0700);
                    string path = "%s/img-%d-%d.png".printf (dir,
                        (int) (GLib.get_real_time () / 1000000),
                        ++_paste_counter);
                    tex.save_to_png (path);
                    // Feed quoted path into the shell. Quoting protects spaces
                    // and special chars; trailing space lets the user keep typing.
                    string quoted = GLib.Shell.quote (path);
                    vte.feed_child ((quoted + " ").data);
                } catch (Error e) {
                    warning ("leafs smart_paste: %s; falling back to text paste", e.message);
                    vte.paste_clipboard ();
                }
            });
        }

        private static string paste_dir () {
            string ush = GLib.Path.build_filename (GLib.Environment.get_user_runtime_dir (), "ush");
            if (GLib.FileUtils.test (ush, GLib.FileTest.IS_DIR))
                return GLib.Path.build_filename (ush, "paste");
            return "%s/leafs-pasted".printf (GLib.Environment.get_tmp_dir ());
        }

        private void _apply_settings (GLib.Settings settings) {
            _apply_settings_to (terminal, settings);
        }

        private void _apply_settings_to (Vte.Terminal vte, GLib.Settings s) {
            var font_desc = new Pango.FontDescription ();
            font_desc.set_family (s.get_string ("font-family"));
            font_desc.set_size (s.get_int ("font-size") * Pango.SCALE);
            vte.set_font (font_desc);
            vte.set_scrollback_lines (s.get_int ("scrollback-lines"));

            string scheme = host_shell_mode ? "auto" : s.get_string ("color-scheme");
            var theme = (scheme == "auto")
                ? Singularity.Core.TerminalThemes.make_auto_theme (host_shell_mode || auto_is_dark ())
                : Singularity.Core.TerminalThemes.get_by_id (scheme);
            if (theme == null)
                theme = Singularity.Core.TerminalThemes.get_by_id ("onedark");
            if (theme != null) {
                Sit.RGBA bg = Sit.RGBA (), fg = Sit.RGBA ();
                bg.parse (theme.background);
                bg.alpha = (float) background_alpha ();
                fg.parse (theme.foreground);
                Sit.RGBA[] palette = new Sit.RGBA[16];
                for (int i = 0; i < 16; i++) {
                    palette[i] = Sit.RGBA ();
                    palette[i].parse (theme.palette[i]);
                }
                vte.set_colors (fg, bg, palette);
            }
        }

        private static double background_alpha () {
            var desktop = Singularity.Core.safe_settings ("dev.sinty.desktop");
            switch (Singularity.Style.BackgroundEffect.read (desktop)) {
                case Singularity.Style.BackgroundEffectMode.LIQUID: return 0.62;
                case Singularity.Style.BackgroundEffectMode.GLASS: return 0.72;
                case Singularity.Style.BackgroundEffectMode.BLUR: return 0.78;
                default: return 1.0;
            }
        }

        private bool auto_is_dark () {
            return Singularity.Style.ThemeMode.get_default ().app_dark ();
        }

        private void _install_context_menu (Vte.Terminal vte) {
            if (vte.get_data<bool> ("leafs-context-menu-installed")) return;
            vte.set_data<bool> ("leafs-context-menu-installed", true);
            var click = new GestureClick ();
            click.button = 3;
            click.pressed.connect ((n, x, y) => {
                var menu = new Singularity.Widgets.ContextMenu (vte);
                Sit.Rectangle rect = { (int) x, (int) y, 1, 1 };
                menu.set_pointing_to (rect);
                if (vte.get_has_selection ())
                    menu.add_item ("Copy", "edit-copy-symbolic", () => vte.copy_clipboard_format (Vte.Format.TEXT));
                menu.add_item ("Paste", "edit-paste-symbolic", () => smart_paste (vte));
                menu.add_separator ();
                menu.add_item ("Clear", "edit-clear-symbolic", () => vte.reset (true, true));
                menu.add_separator ();
                if (paused)
                    menu.add_item ("Resume Leaf", "media-playback-start-symbolic", () => pause (false));
                else
                    menu.add_item ("Pause Leaf", "media-playback-pause-symbolic", () => pause (true));
                menu.add_item ("Pause All Leafs", "media-playback-pause-symbolic", () => pause_all_requested (true));
                menu.add_item ("Resume All Leafs", "media-playback-start-symbolic", () => pause_all_requested (false));
                menu.popup ();
            });
            vte.add_controller (click);
        }

        public string get_working_dir () {
            string? uri = terminal.get_current_directory_uri ();
            if (uri != null) {
                try { return GLib.Filename.from_uri (uri); } catch {}
            }
            return GLib.Environment.get_home_dir ();
        }

        public bool has_focus () {
            return terminal.is_focus ();
        }

        public void redraw_terminals () {
            terminal.queue_resize ();
            terminal.queue_draw ();
        }

        private void start_child (string directory, string[] argv, string[] envv) {
            terminal.spawn_async (
                Vte.PtyFlags.DEFAULT,
                directory,
                argv,
                envv,
                (GLib.SpawnFlags) 0,
                null, -1, null,
                (t, pid, err) => {
                    if (err != null) warning ("LeafPane spawn: %s", err.message);
                    else shell_pid = (int) pid;
                }
            );
        }
    }

}
