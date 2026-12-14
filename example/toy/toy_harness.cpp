// toy_harness.cpp: both conformance harnesses, run against the invented toy OMS.
//
//   ./toy_harness table  ../data/step_cases.json --env=one_stream [--bug=N]
//   ./toy_harness replay ../data/graph_all.json [--bug=N]
//
// Harness 1 (table): build each order straight from the model's view, apply
// one fact, compare; then check a fail-safe rule on every (state, fact) pair
// the model says can't happen.
// Harness 2 (replay): start from a fresh order and drive whole traces through
// the real send paths and step(), comparing after every step.
//
// Reads the JSON the kit's tools write; accepts the TLA+ example's spellings
// ("None", "mod", "type") and the Quint example's ("NotSent", "ModReq", "kind").
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <set>
#include <string>

#include "third_party/json.hpp"
#include "toy_oms.hpp"

using json = nlohmann::json;

// ---- model values <-> toy types ----
static St to_state(const std::string& s) {
    static const std::map<std::string, St> m = {
        {"None", St::None}, {"NotSent", St::None}, {"PendingNew", St::PendingNew},
        {"Live", St::Live}, {"Filled", St::Filled}, {"Cancelled", St::Cancelled},
        {"Rejected", St::Rejected}};
    return m.at(s);
}
static Pend to_pending(const std::string& s) {
    static const std::map<std::string, Pend> m = {
        {"none", Pend::None}, {"NoReq", Pend::None}, {"new", Pend::New}, {"NewReq", Pend::New},
        {"mod", Pend::Mod}, {"ModReq", Pend::Mod}, {"can", Pend::Can}, {"CanReq", Pend::Can}};
    return m.at(s);
}
static const std::string& kind_of(const json& msg) {
    return msg.contains("type") ? msg["type"].get_ref<const std::string&>()
                                : msg["kind"].get_ref<const std::string&>();
}
static Fact to_fact(const json& f) {
    static const std::map<std::string, FactType> m = {
        {"Ack", FactType::Ack}, {"Rej", FactType::Rej}, {"ModAck", FactType::ModAck},
        {"ModRej", FactType::ModRej}, {"CanAck", FactType::CanAck}, {"CanRej", FactType::CanRej},
        {"Fill", FactType::Fill}, {"UnsolCan", FactType::UnsolCan}};
    return {m.at(kind_of(f)), f["q"].get<int>(), f["leaves"].get<int>()};
}
static View to_view(const json& v) {
    View out{to_state(v["mState"]), v["mQty"], v["mCum"], to_pending(v["pending"]), 0};
    if (out.pending == Pend::Mod) out.pend_qty = v["pendQty"];
    return out;
}
static const char* name(St s) {
    const char* n[] = {"None", "PendingNew", "Live", "Filled", "Cancelled", "Rejected"};
    return n[int(s)];
}
static const char* name(Pend p) {
    const char* n[] = {"None", "New", "Mod", "Can"};
    return n[int(p)];
}
static const char* name(FactType t) {
    const char* n[] = {"Ack", "Rej", "ModAck", "ModRej", "CanAck", "CanRej", "Fill", "UnsolCan"};
    return n[int(t)];
}
static std::string str(const View& v) {
    char b[96];
    if (v.pending == Pend::Mod)
        std::snprintf(b, sizeof b, "%s qty=%d cum=%d pending=Mod(%d)", name(v.state), v.qty, v.cum, v.pend_qty);
    else
        std::snprintf(b, sizeof b, "%s qty=%d cum=%d pending=%s", name(v.state), v.qty, v.cum, name(v.pending));
    return b;
}
static std::string str(const Fact& f) {
    char b[64];
    std::snprintf(b, sizeof b, "%s(q=%d, leaves=%d)", name(f.type), f.q, f.leaves);
    return b;
}
static std::string str(const json& step) {   // one replay step, for failure reports
    std::string s = step["action"].get<std::string>();
    if (!step["args"].get<std::string>().empty()) s += "(" + step["args"].get<std::string>() + ")";
    for (const char* part : {"consumed", "appended"})
        if (step.contains(part)) s += std::string("  ") + part + "=" + step[part].dump();
    return s;
}

// ---- harness 1: the step() table ----
static int run_table(const json& rows, const std::string& env) {
    int cases = 0, mismatches = 0;
    std::map<std::string, View> befores;
    std::map<std::string, Fact> facts;
    std::set<std::string> known;
    for (const auto& row : rows) {
        if (!env.empty() && std::find(row["envs"].begin(), row["envs"].end(), env) == row["envs"].end())
            continue;
        const View before = to_view(row["before"]);
        const Fact f = to_fact(row["fact"]);
        const View want = to_view(row["after"]);
        ++cases;
        Order o = concretize(before);
        step(o, f);
        const View got = abstract_view(o);
        if (!(got == want) && ++mismatches <= 3)
            std::printf("  MISMATCH  %s  +  %s\n      want %s\n      got  %s\n",
                        str(before).c_str(), str(f).c_str(), str(want).c_str(), str(got).c_str());
        befores[str(before)] = before;
        facts[str(f)] = f;
        known.insert(str(before) + "|" + str(f));
    }
    // Facts the model says can't arrive in a state. This toy's fail-safe rule:
    // an order that is finished or was never sent stays that way, and cum
    // never goes down. A real codebase defines its own rule.
    int impossible = 0, unsafe = 0;
    for (const auto& [bk, b] : befores)
        for (const auto& [fk, f] : facts) {
            if (known.count(bk + "|" + fk)) continue;
            ++impossible;
            Order o = concretize(b);
            step(o, f);
            const View a = abstract_view(o);
            const bool frozen = terminal(b.state) || b.state == St::None;
            if ((frozen && a.state != b.state) || a.cum < b.cum) {
                if (++unsafe <= 3)
                    std::printf("  UNSAFE    %s  +  %s  ->  %s\n", bk.c_str(), fk.c_str(), str(a).c_str());
            }
        }
    std::printf("table: %d cases, %d mismatches; %d impossible combinations, %d unsafe\n",
                cases, mismatches, impossible, unsafe);
    return mismatches + unsafe ? 1 : 0;
}

// ---- harness 2: replay whole traces ----
static int run_replay(const json& doc) {
    long steps = 0;
    int failed = 0, shown = 0;
    const auto& traces = doc["traces"];
    for (const auto& trace : traces) {
        Order o;
        std::deque<Req> tx;                       // what main put on the wire
        std::map<std::string, std::deque<Fact>> rx;   // what RX queued for main, per stream
        std::string why;
        size_t k = 0;
        for (; k < trace["steps"].size() && why.empty(); ++k) {
            const json& s = trace["steps"][k];
            ++steps;
            // Dispatch on what the step did to the channels, so the action
            // names (TLA+ or Quint spelling) don't matter.
            if (s.contains("appended") && s["appended"].contains("toX")) {
                for (const auto& r : s["appended"]["toX"]) {          // main sends: real send path
                    const std::string kind = kind_of(r);
                    const int q = r["q"];
                    const bool ok = kind == "New" ? send_new(o, q, tx)
                                  : kind == "Mod" ? send_modify(o, q, tx)
                                                  : send_cancel(o, tx);
                    if (!ok) why = "send path refused a request the model allows";
                }
            }
            if (s.contains("consumed") && s["consumed"].contains("toX")) {
                for (const auto& r : s["consumed"]["toX"]) {          // exchange took a request
                    const std::string kind = kind_of(r);
                    const ReqType type = kind == "New" ? ReqType::New : kind == "Mod" ? ReqType::Mod : ReqType::Can;
                    if (tx.empty() || tx.front().type != type || tx.front().q != r["q"].get<int>())
                        why = "exchange answered a request main never sent";
                    else tx.pop_front();
                }
            }
            for (const char* ch : {"toM", "toMT"}) {
                if (s.contains("appended") && s["appended"].contains(ch))
                    for (const auto& f : s["appended"][ch]) rx[ch].push_back(to_fact(f));
                if (s.contains("consumed") && s["consumed"].contains(ch))
                    for (size_t i = 0; i < s["consumed"][ch].size(); ++i) {   // main applies a fact
                        if (rx[ch].empty()) { why = "nothing queued to apply"; break; }
                        step(o, rx[ch].front());
                        rx[ch].pop_front();
                    }
            }
            const View want = to_view(s["view"]);
            const View got = abstract_view(o);
            if (why.empty() && !(got == want))
                why = "state mismatch: want " + str(want) + ", got " + str(got);
        }
        if (!why.empty()) {
            ++failed;
            if (shown++ < 1) {
                std::printf("  trace %d fails at step %zu of %zu: %s\n", trace["id"].get<int>(), k,
                            trace["steps"].size(), why.c_str());
                for (size_t i = 0; i < k; ++i)
                    std::printf("    %2zu  %s\n", i + 1, str(trace["steps"][i]).c_str());
            }
        }
    }
    std::printf("replay: %zu traces, %ld steps, %d traces caught the bug\n", traces.size(), steps, failed);
    return failed ? 1 : 0;
}

int main(int argc, char** argv) {
    if (argc < 3) {
        std::fprintf(stderr, "usage: %s table|replay FILE [--env=NAME] [--bug=1|2|3]\n", argv[0]);
        return 2;
    }
    std::string env;
    for (int i = 3; i < argc; ++i) {
        if (!std::strncmp(argv[i], "--bug=", 6)) {
            const int b = std::atoi(argv[i] + 6);
            g_bugs.cancel_reject_sets_live = b == 1;
            g_bugs.ack_keeps_saved_flag = b == 2;
            g_bugs.ack_always_live = b == 3;
        } else if (!std::strncmp(argv[i], "--env=", 6)) {
            env = argv[i] + 6;
        }
    }
    std::ifstream in(argv[2]);
    if (!in) {
        std::fprintf(stderr, "cannot open %s\n", argv[2]);
        return 2;
    }
    const json doc = json::parse(in);
    return std::strcmp(argv[1], "table") == 0 ? run_table(doc, env) : run_replay(doc);
}
