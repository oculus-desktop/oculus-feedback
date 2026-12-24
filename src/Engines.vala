/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** Everything that can investigate on this person's behalf, and what would be worth installing */
namespace Feedback.Engines {
    private const string APP_ID = "com.oculusdesktop.feedback";

    public class Engine : Object {
        // Remembered as the last choice
        public string id = "";
        public string title = "";
        public string detail = "";

        public AgentInvestigator.Kind agent;
        public string? program = null;

        public Marble.ModelsClient? client = null;
        public Marble.ChatModel? model = null;

        public Investigator create (Scrubber scrubber) {
            if (program != null) {
                return new AgentInvestigator (agent, program, scrubber);
            }

            return new ModelInvestigator (client, model, scrubber, "%s (%s)".printf (model.name, model.origin));
        }
    }

    public class Found : Object {
        // Best first
        public GenericArray<Engine> engines = new GenericArray<Engine> ();
        // A better model than any installed here, which this computer can run
        public ModelChoice.Candidate? offer = null;
    }

    /** Whether a parent leaves this feature on for the account ("agents", "downloads"): the rule Marble applies to "ask" */
    public bool parent_permits (string feature) {
        var dir = Environment.get_variable ("OCULUS_AI_POLICY_DIR") ?? "/var/lib/oculus-family-ai";
        string text;
        try {
            FileUtils.get_contents (Path.build_filename (dir, ((uint) Posix.getuid ()).to_string ()), out text);
        } catch (FileError e) {
            return e.code == FileError.NOENT;
        }

        foreach (unowned var line in text.split ("\n")) {
            if (line.strip () == feature) {
                return true;
            }
        }

        return false;
    }

    public string local_socket () {
        return Environment.get_variable ("OCULUS_MODELS_SOCKET")
            ?? Path.build_filename (Environment.get_user_runtime_dir (), "oculus-models", "api.sock");
    }

    private class Service : Object {
        public Marble.ModelsClient client;
        public GenericArray<ModelChoice.Candidate> ranked;
        public GenericArray<Marble.ChatModel> models = new GenericArray<Marble.ChatModel> ();
    }

    private async string get_json (string socket, string path) throws Error {
        var session = (Soup.Session) Object.new (typeof (Soup.Session),
            "remote-connectable", new UnixSocketAddress (socket), "timeout", 10u, null);
        var message = new Soup.Message ("GET", "http://localhost" + path);
        var body = yield session.send_and_read_async (message, Priority.DEFAULT, null);
        if (message.status_code != 200) {
            throw new IOError.FAILED ("%s answered %u", path, message.status_code);
        }

        return ((string) body.get_data ()).substring (0, (long) body.get_size ());
    }

    private async Service? service (string socket) {
        var result = new Service () { client = new Marble.ModelsClient (socket) };
        result.client.app_id = APP_ID;
        try {
            var installed = new GenericSet<string> (str_hash, str_equal);
            var parser = new Json.Parser ();
            parser.load_from_data (yield get_json (socket, "/v1/models"));
            foreach (var element in parser.get_root ().get_object ().get_array_member ("data").get_elements ()) {
                installed.add (element.get_object ().get_string_member ("id"));
            }

            result.ranked = ModelChoice.rank (yield get_json (socket, "/oculus/v1/catalog"), installed);
        } catch (Error e) {
            debug ("No model service at %s: %s", socket, e.message);
            return null;
        }

        try {
            result.models = yield result.client.list_models ();
        } catch (Error e) {
            debug ("%s", e.message);
        }

        return result;
    }

    private Engine model_engine (Service service, Marble.ChatModel model, string id, string detail) {
        return new Engine () { id = id, title = model.name, detail = detail, client = service.client, model = model };
    }

    private Marble.ChatModel? find_model (Service service, string id) {
        foreach (var model in service.models.data) {
            if (model.id == id) {
                return model;
            }
        }

        return null;
    }

    [DBus (name = "com.oculusdesktop.Pairing1")]
    private interface Pairing : Object {
        public abstract async string peers () throws Error;
        public abstract async string open_channel (string peer, string service) throws Error;
    }

    // A better model on one of the person's other computers, ranked above `floor`
    private async void add_paired (Found found, int floor) {
        try {
            Pairing pairing = yield Bus.get_proxy (BusType.SESSION, "com.oculusdesktop.Pairing1", "/com/oculusdesktop/Pairing1");
            var parser = new Json.Parser ();
            parser.load_from_data (yield pairing.peers ());
            foreach (var element in parser.get_root ().get_array ().get_elements ()) {
                var peer = element.get_object ();
                if (!peer.get_boolean_member_with_default ("online", false)) {
                    continue;
                }

                var name = peer.get_string_member ("name");
                var socket = yield pairing.open_channel (peer.get_string_member ("id"), "oculus-models");
                var remote = yield service (socket);
                if (remote == null) {
                    continue;
                }

                var best = ModelChoice.best_installed (remote.ranked);
                if (best == null || best.rank <= floor) {
                    continue;
                }

                var model = find_model (remote, best.id);
                if (model == null) {
                    continue;
                }

                // Its list says "local" for its own models; from here they are on that computer
                model.origin = "paired:" + name;
                found.engines.add (model_engine (remote, model, "paired:%s:%s".printf (name, model.id),
                    _("Runs on %s, which has a better model for this. Your logs stay here; only what is read is sent there.").printf (name)));
            }
        } catch (Error e) {
            debug ("No paired computers: %s", e.message);
        }
    }

    public async Found discover () {
        var found = new Found ();

        if (parent_permits ("agents")) {
            foreach (var kind in new AgentInvestigator.Kind[] { CLAUDE, CODEX }) {
                var program = AgentInvestigator.find (kind);
                if (program != null && yield AgentInvestigator.signed_in (kind, program)) {
                    found.engines.add (new Engine () {
                        id = "agent:" + kind.binary (),
                        title = kind.label (),
                        detail = _("Your coding agent. It reads files on this PC without changing them, and sends what it reads to its provider."),
                        agent = kind,
                        program = program
                    });
                }
            }
        }

        var local = yield service (local_socket ());
        var best = local != null ? ModelChoice.best_installed (local.ranked) : null;
        yield add_paired (found, best != null ? best.rank : 0);

        if (local != null) {
            if (best != null) {
                var model = find_model (local, best.id);
                if (model != null) {
                    found.engines.add (model_engine (local, model, "local:" + model.id, _("Runs on this PC.")));
                }
            }

            foreach (var model in local.models.data) {
                if (best != null && model.id == best.id) {
                    continue;
                }

                found.engines.add (model_engine (local, model, "%s:%s".printf (model.origin, model.id),
                    model.is_local ? _("Runs on this PC.") : _("A cloud model you have set up.")));
            }

            if (parent_permits ("downloads")) {
                found.offer = ModelChoice.install_offer (local.ranked);
            }
        }

        return found;
    }

    /** Whether there is room for a download of `bytes` where models are kept */
    public bool fits_on_disk (int64 bytes) {
        try {
            var info = File.new_for_path (Environment.get_user_data_dir ()).query_filesystem_info (FileAttribute.FILESYSTEM_FREE);
            return info.get_attribute_uint64 (FileAttribute.FILESYSTEM_FREE) > (uint64) bytes + (5ULL << 30);
        } catch (Error e) {
            return true;
        }
    }
}
