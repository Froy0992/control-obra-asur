// Función "avisos" de Supabase (Edge Function).
// Manda notificaciones al teléfono aunque la app esté cerrada.
// La app la llama cada vez que sube un pendiente, orden de cambio, estimación o nota de bitácora;
// aquí se revisa el registro en la base de datos y se decide a quién avisar.
// Las llaves de envío (VAPID) se crean solas la primera vez y se guardan en la tabla push_vapid.
import { createClient } from "jsr:@supabase/supabase-js@2";
import * as webpush from "jsr:@negrel/webpush@0.5.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (d: unknown, status = 200) =>
  new Response(JSON.stringify(d), { status, headers: { ...cors, "Content-Type": "application/json" } });

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

let llaves: CryptoKeyPair | null = null;
let servidor: webpush.ApplicationServer | null = null;

async function vapid(): Promise<CryptoKeyPair> {
  if (llaves) return llaves;
  const { data } = await db.from("push_vapid").select("llaves").eq("id", 1).maybeSingle();
  if (data) return (llaves = await webpush.importVapidKeys(data.llaves));
  const nuevas = await webpush.generateVapidKeys({ extractable: true });
  const ins = await db.from("push_vapid").insert({ id: 1, llaves: await webpush.exportVapidKeys(nuevas) });
  if (ins.error) {
    const { data: d2, error } = await db.from("push_vapid").select("llaves").eq("id", 1).single();
    if (error) throw error;
    return (llaves = await webpush.importVapidKeys(d2.llaves));
  }
  return (llaves = nuevas);
}

async function app(): Promise<webpush.ApplicationServer> {
  if (!servidor) {
    servidor = await webpush.ApplicationServer.new({
      contactInformation: "mailto:avisos@control-obras.app",
      vapidKeys: await vapid(),
    });
  }
  return servidor;
}

type Perfil = { email: string; nombre: string; rol: string; obra_id: string | null };
type Aviso = { para: string[]; k: string; t: string; b: string };

const N1 = ["gerente", "coordinador"];
const N2 = ["supervision", "supervisor"];

function calcular(col: string, id: string, d: Record<string, any>, obra: string, perfiles: Perfil[]): Aviso[] {
  const nivel1 = perfiles.filter((p) => N1.includes(p.rol)).map((p) => p.email);
  const sup = perfiles.filter((p) => N2.includes(p.rol) && p.obra_id === d.obraId).map((p) => p.email);
  const out: Aviso[] = [];
  const upd = d.upd || "";
  if (col === "pendientes") {
    const est = d.estado || "pendiente";
    if (["pendiente", "proceso"].includes(est) && d.asignadoId)
      out.push({ para: [String(d.asignadoId).toLowerCase()], k: `pen:${id}:${d.asignadoId}`, t: "Te asignaron un pendiente", b: `${d.titulo || ""} · ${obra}` });
    if (est === "porSup")
      out.push({ para: sup, k: `porsup:${id}:${upd}`, t: "Pendiente terminado: da tu visto bueno", b: `${d.titulo || ""} · ${obra}` });
    if (est === "porAdm")
      out.push({ para: nivel1, k: `appen:${id}:${upd}`, t: "Pendiente terminado por aprobar", b: `${d.titulo || ""} · ${obra}` });
  }
  if (col === "ordenes" && d.estado === "enviada")
    out.push({ para: nivel1, k: `apoc:${id}:${upd}`, t: "Orden de cambio por autorizar", b: `${d.folio || ""} · ${d.titulo || ""} · ${obra}` });
  if (col === "estimaciones" && (d.estado === "revision" || d.aprobFecha === "pendiente"))
    out.push({
      para: nivel1,
      k: `apest:${id}:${d.estado}:${d.aprobFecha || ""}`,
      t: d.aprobFecha === "pendiente" ? "Estimación con fechas posteriores por aprobar" : "Estimación por autorizar",
      b: `Estimación ${d.numero || ""} · ${obra}`,
    });
  if (col === "bitacora") {
    if (d.critica === "si")
      out.push({ para: nivel1, k: `bit:${id}`, t: "Nota urgente en bitácora: requiere atención inmediata", b: `${d.tipo || ""} · ${obra} · ${d.por || ""}: ${String(d.texto || "").slice(0, 90)}` });
    else if (["cargada", "revision"].includes(d.estado))
      out.push({ para: nivel1, k: `apbit:${id}:${d.estado}`, t: "Nota de bitácora por aprobar", b: `${d.tipo || ""} · ${obra} · ${d.por || ""}` });
  }
  return out;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await db.auth.getUser(token);
    const yo = (u?.user?.email || "").toLowerCase();
    if (!yo) return json({ error: "sin sesión" }, 401);
    const { data: perfiles } = await db.from("perfiles").select("*");
    const pf = (perfiles || []) as Perfil[];
    if (!pf.some((p) => p.email === yo)) return json({ error: "sin puesto" }, 403);

    const body = await req.json().catch(() => ({}));
    if (body.accion === "clave") return json({ clave: await webpush.exportApplicationServerKey(await vapid()) });
    if (body.accion !== "aviso" || !body.id) return json({ error: "acción no válida" }, 400);

    const { data: r } = await db.from("registros").select("*").eq("id", String(body.id)).maybeSingle();
    if (!r || r.deleted || !r.data) return json({ enviados: 0 });
    let obra = "";
    if (r.obra_id) {
      const { data: o } = await db.from("registros").select("data").eq("id", r.obra_id).maybeSingle();
      obra = [o?.data?.aeropuerto, o?.data?.numero].filter(Boolean).join(" · ");
    }
    const avisos = calcular(r.col, r.id, r.data, obra, pf);
    let enviados = 0;
    for (const a of avisos) {
      const para = [...new Set(a.para)].filter((e) => e && e !== yo);
      if (!para.length) continue;
      // Cada aviso se manda una sola vez
      const { data: nuevo } = await db.from("avisos_enviados").upsert({ clave: a.k }, { onConflict: "clave", ignoreDuplicates: true }).select();
      if (!nuevo || !nuevo.length) continue;
      const { data: subs } = await db.from("push_subs").select("*").in("email", para);
      const srv = await app();
      for (const s of subs || []) {
        try {
          await srv.subscribe(s.sub).pushTextMessage(JSON.stringify({ title: a.t, body: a.b, tag: a.k }), {});
          enviados++;
        } catch (e) {
          if (e instanceof webpush.PushMessageError && (e.isGone() || e.response.status === 404))
            await db.from("push_subs").delete().eq("endpoint", s.endpoint);
          else console.error(String(e));
        }
      }
    }
    return json({ enviados });
  } catch (e) {
    console.error(e);
    return json({ error: String((e as Error)?.message || e) }, 500);
  }
});
