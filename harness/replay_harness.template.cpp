// TEMPLATE: the replay harness (harness 2).
//
// Replays traces made by tools/graph_traces.py (or tools/itf_to_traces.py)
// through the real OMS code: every trace starts from a fresh system, every
// step goes through the same entry point production uses, and main's state is
// compared with the model's view after every step.
//
// It does not compile until the TODOs are filled in for this codebase. Build
// it as a test binary only; nothing here belongs in production code.
// example/toy/toy_harness.cpp is a complete, working version for the invented
// toy OMS.
#include <cstdio>
#include <fstream>
#include <functional>
#include <map>
#include <string>

#include <nlohmann/json.hpp>   // or the JSON reader the codebase already uses

// TODO: the OMS headers for order state, the send paths, the fact record main
// pops from the RX queue, and the function main uses to apply a fact.

using json = nlohmann::json;

// Everything one trace touches. Built fresh for every trace, so no trace can
// depend on what an earlier one left behind.
struct World {
    // TODO: main's order store, in its start-of-day state
    // TODO: a fake TX sink that records what main would have put on the wire
    //       (so sends can be checked without a NIC)
    // TODO: the queue(s) main pops facts from, one per channel in the model
    // TODO: a clock the harness controls, if the code reads time
};

// TODO: the abstraction function, the same one the step() table test uses:
// main's state -> exactly the model's view (same keys, same --only-if and
// --flatten rules as the trace generator).
static json abstract(const World& w);

// TODO: compare what the send path produced with what the model sent.
static std::string check_sent(World& w, const json& model_requests);

// A handler does what one model action does, through the real entry points.
// It returns "" on success or a reason for the failure.
using Handler = std::function<std::string(World&, const json& step)>;

static const std::map<std::string, Handler> handlers = {
    // ---- main's own actions: call the real send path, check the TX sink ----
    // {"SendNew", [](World& w, const json& s) {
    //     const json& req = s["appended"]["toX"][0];
    //     if (!/* real send path */) return std::string("send refused a request the model allows");
    //     return check_sent(w, s["appended"]["toX"]);
    // }},
    //
    // ---- the exchange answering main's oldest request ----
    // The request the model consumed must be the oldest one main sent. The
    // fact it produced goes into main's queue: as a ready-made fact, or (for
    // an end-to-end test) encoded as wire bytes and pushed through the RX
    // thread's parser.
    // {"ExchReceive", [](World& w, const json& s) { ... }},
    //
    // ---- spontaneous exchange events: fills, unsolicited cancels ----
    // {"ExchFill", ...}, {"ExchUnsolicitedCancel", ...},
    //
    // ---- main applying its oldest fact: one iteration of the apply path ----
    // {"MainApply", ...}, {"MainApplyTrade", ...},
    //
    // ---- time and session events, if the model has them ----
    // {"Tick", ...}, {"Disconnect", ...}, {"Reconnect", ...},
};

static void print_trace(const json& trace, size_t upto) {
    for (size_t i = 0; i < upto && i < trace["steps"].size(); ++i) {
        const json& s = trace["steps"][i];
        std::printf("    %2zu  %s(%s)", i + 1, s["action"].get<std::string>().c_str(),
                    s["args"].get<std::string>().c_str());
        if (s.contains("consumed")) std::printf("  consumed=%s", s["consumed"].dump().c_str());
        if (s.contains("appended")) std::printf("  appended=%s", s["appended"].dump().c_str());
        std::printf("\n");
    }
}

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s TRACES.json [--keep-going]\n", argv[0]);
        return 2;
    }
    const bool keep_going = argc > 2 && std::string(argv[2]) == "--keep-going";
    std::ifstream in(argv[1]);
    const json doc = json::parse(in);

    long steps = 0;
    int failed = 0;
    for (const json& trace : doc["traces"]) {
        World w;                                   // fresh system for every trace
        std::string why;
        size_t k = 0;
        for (; k < trace["steps"].size() && why.empty(); ++k) {
            const json& s = trace["steps"][k];
            ++steps;
            auto h = handlers.find(s["action"].get<std::string>());
            if (h == handlers.end()) {
                why = "no handler for action " + s["action"].get<std::string>();
                break;
            }
            why = h->second(w, s);
            if (why.empty()) {
                const json got = abstract(w);
                if (got != s["view"])
                    why = "state mismatch\n      want " + s["view"].dump() + "\n      got  " + got.dump();
            }
        }
        if (!why.empty()) {
            ++failed;
            std::printf("trace %d fails at step %zu of %zu: %s\n", trace["id"].get<int>(), k,
                        trace["steps"].size(), why.c_str());
            print_trace(trace, k);
            if (!keep_going) break;    // traces are ordered shallow-first: the first failure is short
        }
    }
    std::printf("%zu traces, %ld steps replayed, %d failed\n", doc["traces"].size(), steps, failed);
    return failed ? 1 : 0;
}
