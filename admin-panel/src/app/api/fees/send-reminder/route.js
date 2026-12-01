import { NextResponse } from "next/server";
import { getAdminClient, requireAdminSession } from "@/lib/apiAuth";

// REQ-FEAT-030: wires the Fees page's "Send Reminder" button (previously a
// stub alert, "...FCM integration pending") to the real send-push Edge
// Function. This route exists because send-push's shared secret
// (get_app_secret RPC, SUPABASE_PUSH_INFRA.sql) must only ever be read
// server-side - the browser never sees it.
//
// Two shapes, matching the Fees page's two message modes:
// - { recipients: [{ studentId, title, body }] } - one personalized push per
//   selected student (each already has its own templated message built
//   client-side from feesMap/templates, since {name}/{amount}/{roll} differ
//   per student).
// - { audience: "students", title, body } - one shared message to every
//   student device (the "Send to all students" custom-message mode).
export async function POST(request) {
  try {
    const supabaseAdmin = getAdminClient();
    if (!supabaseAdmin) {
      return NextResponse.json({ error: "Server configuration error: missing service key" }, { status: 500 });
    }
    const { errorResponse } = await requireAdminSession(request, supabaseAdmin);
    if (errorResponse) return errorResponse;

    const body = await request.json();
    const { recipients, audience, title, text } = body;

    const { data: secret, error: secretErr } = await supabaseAdmin.rpc("get_app_secret", { p_name: "push_function_secret" });
    if (secretErr || !secret) {
      return NextResponse.json({ error: "Push not configured on the server." }, { status: 500 });
    }

    const sendPushUrl = `${process.env.NEXT_PUBLIC_SUPABASE_URL}/functions/v1/send-push`;
    const callSendPush = async (payload) => {
      const res = await fetch(sendPushUrl, {
        method: "POST",
        headers: { "Content-Type": "application/json", "x-push-secret": secret },
        body: JSON.stringify(payload),
      });
      return res.json().catch(() => ({}));
    };

    if (audience === "students") {
      if (!title || !text) {
        return NextResponse.json({ error: "title and text are required" }, { status: 400 });
      }
      const result = await callSendPush({ audience: "students", title, body: text, data: { type: "fee_reminder" } });
      return NextResponse.json({ success: true, ...result });
    }

    if (!Array.isArray(recipients) || recipients.length === 0) {
      return NextResponse.json({ error: "recipients is required" }, { status: 400 });
    }

    const results = await Promise.all(
      recipients.map((r) =>
        callSendPush({
          targets: [{ subject_type: "student", subject_id: r.studentId }],
          title: r.title,
          body: r.body,
          data: { type: "fee_reminder" },
        })
      )
    );
    const configured = results.every((r) => r.configured);
    const sent = results.reduce((n, r) => n + (r.sent || 0), 0);
    return NextResponse.json({ success: true, requested: recipients.length, sent, configured });
  } catch (err) {
    return NextResponse.json({ error: err.message || "Failed to send reminder" }, { status: 500 });
  }
}
