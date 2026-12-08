namespace Singularity.Apps {

    internal bool host_shell_mode = false;

    internal const string HOST_SHELL_ACCENT = "#9b1c1c";

    private const string HOST_SHELL_WARNING = "This shell runs directly on Sinty OS, outside the ush sandbox that normally protects your system and your files. Anything you run here can read, change or delete whatever your account can reach. A single mistyped command, such as rm -rf on the wrong folder, can erase your files for good.";

    private const string HOST_SHELL_LIMITS = "Your home and personal folders cannot be deleted from here, and a program that deletes many files is paused until you allow it. That only limits the damage; it does not undo it. Continue only if you know what you are doing.";

    private const string HOST_SHELL_QUESTION = "Type \033[1m\"yes\"\033[0m to continue, or \033[1m\"yes, always\"\033[0m to continue and never ask again. Anything else closes this terminal.";

    internal string host_shell_marker () {
        return GLib.Path.build_filename (
            GLib.Environment.get_user_config_dir (),
            "singularity", "leafs", "host-shell-accepted");
    }

    internal string[] host_shell_argv () {
        string fnsh = GLib.Environment.find_program_in_path ("fnsh") ?? "/usr/bin/fnsh";
        if (GLib.FileUtils.test ("/usr/bin/ush", GLib.FileTest.IS_EXECUTABLE))
            return { "/usr/bin/ush", "--guard", "--", fnsh };
        return { fnsh };
    }

    internal int host_shell_visible_length (string text) {
        int length = 0;
        bool escape = false;
        unichar c;
        int index = 0;
        while (text.get_next_char (ref index, out c)) {
            if (escape) {
                if (c == 'm') escape = false;
                continue;
            }
            if (c == 0x1b) {
                escape = true;
                continue;
            }
            length++;
        }
        return length;
    }

    internal string host_shell_fold (string text, int columns) {
        var out = new GLib.StringBuilder ();
        int used = 0;
        foreach (string word in text.split (" ")) {
            int width = host_shell_visible_length (word);
            if (used > 0 && used + 1 + width > columns) {
                out.append ("\r\n");
                used = 0;
            } else if (used > 0) {
                out.append_c (' ');
                used++;
            }
            out.append (word);
            used += width;
        }
        return out.str;
    }

    internal enum HostShellAnswer {
        ONCE,
        ALWAYS,
        REFUSED
    }

    internal HostShellAnswer host_shell_judge (string typed) {
        string answer = typed.strip ().down ();
        if (answer == "yes") return HostShellAnswer.ONCE;
        if (answer == "yes, always" || answer == "yes always" || answer == "yes, always remember this")
            return HostShellAnswer.ALWAYS;
        return HostShellAnswer.REFUSED;
    }

    internal string host_shell_without_last (string typed) {
        long count = typed.char_count ();
        if (count <= 1) return "";
        return typed.substring (0, typed.index_of_nth_char (count - 1));
    }

    internal class HostShellGate : GLib.Object {
        public signal void accepted ();
        public signal void refused ();

        private Vte.Terminal terminal;
        private string typed = "";
        private ulong commit_handler = 0;
        private bool asking = false;
        private bool settled = false;

        public HostShellGate (Vte.Terminal terminal) {
            this.terminal = terminal;
        }

        public static bool needed () {
            return !GLib.FileUtils.test (host_shell_marker (), GLib.FileTest.EXISTS);
        }

        public void run () {
            commit_handler = terminal.commit.connect (on_commit);
            int tries = 0;
            GLib.Timeout.add (100, () => {
                tries++;
                if (terminal.get_column_count () == 80 && tries < 10)
                    return GLib.Source.CONTINUE;
                show ();
                return GLib.Source.REMOVE;
            });
        }

        private void write (string text) {
            terminal.feed (text.data);
        }

        private void show () {
            int columns = (int) terminal.get_column_count ();
            if (columns <= 20) columns = 80;
            write ("\033[1;31mHOST SHELL\033[0m\r\n\r\n");
            write (host_shell_fold (HOST_SHELL_WARNING, columns) + "\r\n\r\n");
            write (host_shell_fold (HOST_SHELL_LIMITS, columns) + "\r\n");
            write ("\r\n" + host_shell_fold (HOST_SHELL_QUESTION, columns) + "\r\n");
            write ("\r\n> ");
            asking = true;
        }

        private void on_commit (string text, uint size) {
            if (!asking || settled) return;
            unichar c;
            int index = 0;
            while (text.get_next_char (ref index, out c)) {
                if (c == '\r' || c == '\n') {
                    finish ();
                    return;
                }
                if (c == 0x03 || c == 0x04) {
                    settle (false);
                    return;
                }
                if (c == 0x7f || c == 0x08) {
                    if (typed != "") {
                        typed = host_shell_without_last (typed);
                        write ("\b \b");
                    }
                    continue;
                }
                if (c < 0x20) continue;
                typed += c.to_string ();
                write (c.to_string ());
            }
        }

        private void finish () {
            write ("\r\n");
            switch (host_shell_judge (typed)) {
                case HostShellAnswer.ONCE:
                    settle (true);
                    break;
                case HostShellAnswer.ALWAYS:
                    remember ();
                    settle (true);
                    break;
                default:
                    settle (false);
                    break;
            }
        }

        private void remember () {
            string marker = host_shell_marker ();
            GLib.DirUtils.create_with_parents (GLib.Path.get_dirname (marker), 0755);
            try {
                GLib.FileUtils.set_contents (marker, "");
            } catch (GLib.FileError e) {
                warning ("host shell: cannot remember the answer: %s", e.message);
            }
        }

        private void settle (bool yes) {
            settled = true;
            asking = false;
            if (commit_handler != 0) {
                terminal.disconnect (commit_handler);
                commit_handler = 0;
            }
            if (yes) {
                write ("\r\n");
                accepted ();
            } else {
                refused ();
            }
        }
    }
}
