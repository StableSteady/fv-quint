// toy_oms.hpp
//
// INVENTED toy OMS for the worked example. It implements the example model
// (example/tla/OmsOrder.tla, example/quint/OmsOrder.qnt) and has nothing to do
// with any real codebase.
//
// One design choice makes it realistic: modifies are applied optimistically.
// As soon as a modify is sent, `qty` holds the requested quantity, and the
// confirmed quantity is saved so a reject can restore it. The saved quantity
// and its flag are hidden state: the model's view of an order doesn't have them.
#pragma once
#include <deque>

enum class St { None, PendingNew, Live, Filled, Cancelled, Rejected };
enum class Pend { None, New, Mod, Can };
enum class FactType { Ack, Rej, ModAck, ModRej, CanAck, CanRej, Fill, UnsolCan };
enum class ReqType { New, Mod, Can };

struct Fact { FactType type; int q; int leaves; };
struct Req { ReqType type; int q; };

// Seeded bugs for the walkthrough, off by default.
struct Bugs {
    bool cancel_reject_sets_live = false;   // 1: step() logic bug
    bool ack_keeps_saved_flag = false;      // 2: hidden state carried between steps
    bool ack_always_live = false;           // 3: unsafe on a fact the model says can't arrive
};
inline Bugs g_bugs;

struct Order {
    St   state   = St::None;
    int  qty     = 0;      // working quantity: a modify's quantity as soon as it is sent
    int  cum     = 0;
    Pend pending = Pend::None;
    // hidden from the model's view
    int  saved_qty = 0;    // confirmed quantity, saved when a modify is sent
    bool saved     = false;
};

inline bool terminal(St s) { return s == St::Filled || s == St::Cancelled || s == St::Rejected; }
inline bool working(St s) { return s == St::PendingNew || s == St::Live; }

// ---- send paths: what the strategy calls ----
inline bool send_new(Order& o, int q, std::deque<Req>& tx) {
    if (o.state != St::None) return false;
    o.state = St::PendingNew;
    o.qty = q;
    o.pending = Pend::New;
    tx.push_back({ReqType::New, q});
    return true;
}

inline bool send_modify(Order& o, int q, std::deque<Req>& tx) {
    if (o.state != St::Live || o.pending != Pend::None || q == o.qty || q <= o.cum) return false;
    if (!o.saved) {            // save once, so re-sending a modify keeps the confirmed qty
        o.saved_qty = o.qty;
        o.saved = true;
    }
    o.qty = q;
    o.pending = Pend::Mod;
    tx.push_back({ReqType::Mod, q});
    return true;
}

inline bool send_cancel(Order& o, std::deque<Req>& tx) {
    if (o.state != St::Live || o.pending != Pend::None) return false;
    o.pending = Pend::Can;
    tx.push_back({ReqType::Can, 0});
    return true;
}

// ---- step(): apply one fact from the RX queue ----
inline void clear(Order& o, Pend kind) {
    if (o.pending == kind) o.pending = Pend::None;
}

inline void step(Order& o, const Fact& f) {
    switch (f.type) {
    case FactType::Ack:
        if (o.state == St::PendingNew || g_bugs.ack_always_live) o.state = St::Live;
        clear(o, Pend::New);
        break;
    case FactType::Rej:
        if (o.state == St::PendingNew) o.state = St::Rejected;
        clear(o, Pend::New);
        break;
    case FactType::Fill:
        o.cum += f.q;                                   // position always moves
        if (f.leaves == 0 && working(o.state)) o.state = St::Filled;
        break;
    case FactType::ModAck:
        if (o.pending == Pend::Mod) {
            o.qty = f.q;
            if (!g_bugs.ack_keeps_saved_flag) o.saved = false;
            o.pending = Pend::None;
        }
        break;
    case FactType::ModRej:
        if (o.pending == Pend::Mod) {
            o.qty = o.saved_qty;                        // undo the optimistic modify
            o.saved = false;
            o.pending = Pend::None;
        }
        break;
    case FactType::CanAck:
        if (working(o.state)) o.state = St::Cancelled;
        clear(o, Pend::Can);
        break;
    case FactType::CanRej:
        if (g_bugs.cancel_reject_sets_live) o.state = St::Live;
        clear(o, Pend::Can);
        break;
    case FactType::UnsolCan:
        if (working(o.state)) o.state = St::Cancelled;
        break;
    }
}

// ---- the abstraction: the model's view of an order ----
struct View {
    St state; int qty; int cum; Pend pending; int pend_qty;   // pend_qty only while a modify is pending
    bool operator==(const View&) const = default;
};

inline View abstract_view(const Order& o) {
    const bool mod = o.pending == Pend::Mod;
    return {o.state, mod ? o.saved_qty : o.qty, o.cum, o.pending, mod ? o.qty : 0};
}

// Only the step() table needs this: build an order directly from a view.
// The hidden fields get the values a "clean" order in that view would have.
inline Order concretize(const View& v) {
    Order o;
    o.state = v.state;
    o.cum = v.cum;
    o.pending = v.pending;
    if (v.pending == Pend::Mod) {
        o.qty = v.pend_qty;
        o.saved_qty = v.qty;
        o.saved = true;
    } else {
        o.qty = v.qty;
    }
    return o;
}
