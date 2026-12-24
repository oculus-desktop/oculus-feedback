/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * The only shell commands a coding agent may run while it investigates a report. Logs are untrusted text, so this is
 * checked for every command, not left to the agent's own allow rules.
 */
namespace Feedback.CommandCheck {
    public bool allowed (string command) {
        if (!single_command (command)) {
            return false;
        }

        string[] argv;
        try {
            Shell.parse_argv (command, out argv);
        } catch (ShellError e) {
            return false;
        }

        if (argv.length == 0) {
            return false;
        }

        switch (argv[0]) {
            case "journalctl":
                return !has_option (argv, { "--vacuum", "--rot", "--flu", "--syn", "--rel", "--smart", "--setup", "--update", "--cursor-file" });
            case "coredumpctl":
                return subcommand_is (argv, { "info", "list" }) && !has_option (argv, { "--out", "--debug", "--root", "--image" })
                    && !has_short_option (argv, 'o') && !has_short_option (argv, 'A');
            case "rpm":
                return argv.length > 1 && argv[1].has_prefix ("-q")
                    && !has_option (argv, { "--eval", "--define", "--pipe", "--load", "--macros", "--rcfile" })
                    && !has_short_option (argv, 'E') && !has_short_option (argv, 'D');
            case "flatpak":
                return argv.length > 1 && (argv[1] == "info" || argv[1] == "list");
            case "rpm-ostree":
                return argv.length > 1 && argv[1] == "status";
            default:
                return false;
        }
    }

    // No pipes, lists, redirections, substitutions or second lines. Inside quotes "a|b" is only a search pattern.
    private bool single_command (string command) {
        char quote = 0;
        for (int i = 0; i < command.length; i++) {
            var c = command[i];
            if (c == '\n' || c == '\r') {
                return false;
            }

            if (quote == '\'') {
                if (c == quote) {
                    quote = 0;
                }
            } else if (quote == '"') {
                // The shell still expands these between double quotes
                if (c == '$' || c == '`') {
                    return false;
                }
                if (c == '\\') {
                    i++;
                    if (i < command.length && (command[i] == '\n' || command[i] == '\r')) {
                        return false;
                    }
                } else if (c == quote) {
                    quote = 0;
                }
            } else if (c == '\'' || c == '"') {
                quote = c;
            } else if (";&|<>$`(){}\\".index_of_char (c) >= 0) {
                return false;
            }
        }

        return quote == 0;
    }

    private bool subcommand_is (string[] argv, string[] names) {
        for (int i = 1; i < argv.length; i++) {
            if (!argv[i].has_prefix ("-")) {
                return argv[i] in names;
            }
        }

        // "coredumpctl" alone lists
        return true;
    }

    // Whether an argument is one of `options`, or could be shortened to one of them ("--vac" for "--vacuum-size")
    private bool has_option (string[] argv, string[] options) {
        foreach (unowned var arg in argv) {
            var equals = arg.index_of_char ('=');
            var name = equals < 0 ? arg : arg.substring (0, equals);
            if (!name.has_prefix ("--") || name.length < 3) {
                continue;
            }

            foreach (unowned var option in options) {
                if (name.has_prefix (option) || option.has_prefix (name)) {
                    return true;
                }
            }
        }

        return false;
    }

    private bool has_short_option (string[] argv, char letter) {
        foreach (unowned var arg in argv) {
            if (arg.length > 1 && arg[0] == '-' && arg[1] != '-' && arg.index_of_char (letter) > 0) {
                return true;
            }
        }

        return false;
    }
}
