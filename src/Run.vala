/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** Running the commands a report is made from */
namespace Feedback.Run {
    public class Result : Object {
        public int status = -1;
        public string output = "";
        public string errors = "";

        public bool ok {
            get { return status == 0; }
        }
    }

    /** Runs `argv` and collects what it prints; a command that is not there gives a failed result */
    public async Result command (string[] argv, string? input = null, Cancellable? cancel = null) {
        var result = new Result ();
        try {
            var flags = SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE;
            if (input != null) {
                flags |= SubprocessFlags.STDIN_PIPE;
            }

            var process = new Subprocess.newv (argv, flags);
            string? output, errors;
            yield process.communicate_utf8_async (input, cancel, out output, out errors);
            result.output = output ?? "";
            result.errors = errors ?? "";
            result.status = process.get_if_exited () ? process.get_exit_status () : -1;
        } catch (Error e) {
            result.errors = e.message;
        }

        return result;
    }
}
