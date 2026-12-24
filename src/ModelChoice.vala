/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Which model of a model service is best at finding faults. The catalog ranks them (`debug_rank`, higher is better); a
 * catalog that ranks none is from before that, and its coding models stand in.
 */
namespace Feedback.ModelChoice {
    public class Candidate : Object {
        public string id = "";
        public string name = "";
        public string licence = "";
        public int rank = 0;
        public int64 download_bytes = 0;
        // "gpu", "gpu-offload", "cpu", "npu" or "none"
        public string placement = "none";
        public bool installed = false;

        public bool runs {
            get { return placement != "none"; }
        }
    }

    /**
     * @param catalog_json the service's /oculus/v1/catalog
     * @param installed ids of the models it has
     * @return the models fit for debugging, best first
     */
    public GenericArray<Candidate> rank (string catalog_json, GenericSet<string> installed) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (catalog_json);
        var entries = parser.get_root ().get_object ().get_array_member ("models").get_elements ();

        bool ranked = false;
        foreach (var element in entries) {
            ranked = ranked || element.get_object ().has_member ("debug_rank");
        }

        var result = new GenericArray<Candidate> ();
        foreach (var element in entries) {
            var model = element.get_object ();
            var kind = model.get_string_member_with_default ("kind", "");
            if (kind != "chat" && kind != "coding") {
                continue;
            }

            var candidate = new Candidate () {
                id = model.get_string_member ("id"),
                name = model.get_string_member_with_default ("name", model.get_string_member ("id")),
                licence = model.get_string_member_with_default ("licence", ""),
                download_bytes = model.get_int_member_with_default ("download_bytes", 0)
            };
            if (ranked) {
                candidate.rank = (int) model.get_int_member_with_default ("debug_rank", 0);
            } else if (kind == "coding") {
                // Larger is better
                candidate.rank = 1 + (int) (candidate.download_bytes >> 30);
            }

            if (candidate.rank <= 0) {
                continue;
            }

            if (model.has_member ("fit")) {
                candidate.placement = model.get_object_member ("fit").get_string_member_with_default ("placement", "none");
            }

            candidate.installed = installed.contains (candidate.id);
            result.add (candidate);
        }

        result.sort_with_data ((a, b) => b.rank - a.rank);
        return result;
    }

    /** The best of them this computer can run now */
    public Candidate? best_installed (GenericArray<Candidate> ranked) {
        for (uint i = 0; i < ranked.length; i++) {
            if (ranked[i].installed && ranked[i].runs) {
                return ranked[i];
            }
        }

        return null;
    }

    /** The model worth offering to install: the best this computer can run, when nothing as good is installed */
    public Candidate? install_offer (GenericArray<Candidate> ranked) {
        for (uint i = 0; i < ranked.length; i++) {
            if (ranked[i].runs) {
                return ranked[i].installed ? null : ranked[i];
            }
        }

        return null;
    }
}
