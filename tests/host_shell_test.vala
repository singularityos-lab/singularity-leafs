using Singularity.Apps;

void main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/host-shell/answers", () => {
        assert (host_shell_judge ("yes") == HostShellAnswer.ONCE);
        assert (host_shell_judge ("  YES ") == HostShellAnswer.ONCE);
        assert (host_shell_judge ("Yes, Always") == HostShellAnswer.ALWAYS);
        assert (host_shell_judge ("yes always") == HostShellAnswer.ALWAYS);
        assert (host_shell_judge ("yes, always remember this") == HostShellAnswer.ALWAYS);
        assert (host_shell_judge ("y") == HostShellAnswer.REFUSED);
        assert (host_shell_judge ("") == HostShellAnswer.REFUSED);
        assert (host_shell_judge ("yes please") == HostShellAnswer.REFUSED);
    });

    Test.add_func ("/host-shell/fold", () => {
        assert (host_shell_fold ("one two three four", 9) == "one two\r\nthree\r\nfour");
        assert (host_shell_fold ("Type \033[1m\"yes\"\033[0m now", 10) == "Type \033[1m\"yes\"\033[0m\r\nnow");
        assert (host_shell_visible_length ("\033[1;31mHOST\033[0m") == 4);
    });

    Test.add_func ("/host-shell/erase", () => {
        assert (host_shell_without_last ("yes") == "ye");
        assert (host_shell_without_last ("sì") == "s");
        assert (host_shell_without_last ("y") == "");
        assert (host_shell_without_last ("") == "");
    });

    Test.add_func ("/host-shell/command", () => {
        string[] argv = host_shell_argv ();
        assert (argv.length >= 1);
        assert (argv[argv.length - 1].has_suffix ("fnsh"));
        foreach (string arg in argv) {
            assert (!arg.has_suffix ("/sh") && !arg.has_suffix ("bash"));
        }
    });

    Test.run ();
}
