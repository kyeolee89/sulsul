// 술술 개인 사전과 다듬기 지시를 여러 기기에서 같이 쓰기 위한 Worker.
// Mac은 scripts/sync-dictionary.sh 로 주고받고, iPhone·Android 앱은 받기 전용 주소로 받는다.
//
//   GET /dictionary.csv   사전을 돌려준다. 머리글 x-sulsul-version 에 판 표시를 싣는다
//   PUT /dictionary.csv   사전을 바꾼다. 바로 전 판은 dictionary.prev.csv 로 남긴다
//   GET /style.txt        다듬기 지시(스타일 지시)를 돌려준다
//   PUT /style.txt        다듬기 지시를 바꾼다. 바로 전 판은 style.prev.txt 로 남긴다
//
// 모든 요청은 x-sulsul-key · x-sulsul-secret 머리글이 Worker 비밀값 DICT_KEY · DICT_SECRET 과
// 둘 다 같아야 한다. 하나라도 다르면 경로와 상관없이 401 이다.
// 받기(GET)는 머리글 대신 주소에 ?key=…&secret=… 로 줘도 된다. 브라우저나 curl 한 줄, 휴대폰 앱이 받으려는 것이다.
// 주소는 기록에 남기 쉬우므로, 주소로 인증한 요청은 받기만 되고 올리기는 403 이다.
// PUT 에 x-sulsul-base-version 을 주면 서버 판이 그 값일 때만 바꾸고(서버가 비어 있으면 none), 아니면 409 다.
// 다른 Mac 이 그 사이 올린 것을 모르고 덮어쓰지 않게 하려는 것이다.

const FILES = {
  "/dictionary.csv": {
    current: "dictionary.csv",
    previous: "dictionary.prev.csv",
    contentType: "text/csv; charset=utf-8",
    maxBytes: 512 * 1024,
    missing: "사전이 아직 없습니다",
    check: (text) => (text.split("\n", 1)[0].includes("표기") ? null : "술술 사전 형식이 아닙니다"),
  },
  "/style.txt": {
    current: "style.txt",
    previous: "style.prev.txt",
    contentType: "text/plain; charset=utf-8",
    maxBytes: 32 * 1024,
    missing: "다듬기 지시가 아직 없습니다",
    check: (text) => (text.trim() ? null : "다듬기 지시가 비어 있습니다"),
  },
};

export default {
  async fetch(request, env) {
    if (!env.DICT_KEY || !env.DICT_SECRET) return reply(503, "비밀값(DICT_KEY, DICT_SECRET)이 설정되지 않았습니다");
    const url = new URL(request.url);
    const viaUrl = url.searchParams.has("key") || url.searchParams.has("secret");
    const given = viaUrl
      ? { key: url.searchParams.get("key"), secret: url.searchParams.get("secret") }
      : { key: request.headers.get("x-sulsul-key"), secret: request.headers.get("x-sulsul-secret") };
    if (!(await authorized(given, env))) return reply(401, "unauthorized");
    const file = FILES[url.pathname];
    if (!file) return reply(404, "not found");
    if (viaUrl && request.method !== "GET") return reply(403, "주소에 키를 넣은 요청은 받기만 됩니다");

    if (request.method === "GET") {
      const object = await env.STORE.get(file.current);
      if (!object) return reply(404, file.missing);
      return new Response(object.body, {
        headers: { "content-type": file.contentType, "cache-control": "no-store", "x-sulsul-version": object.etag },
      });
    }

    if (request.method === "PUT") {
      const body = await request.arrayBuffer();
      if (body.byteLength === 0 || body.byteLength > file.maxBytes) {
        return reply(413, `크기는 1~${file.maxBytes}바이트여야 합니다`);
      }
      let text;
      try {
        text = new TextDecoder("utf-8", { fatal: true }).decode(body);
      } catch {
        return reply(400, "UTF-8 이 아닙니다");
      }
      const problem = file.check(text);
      if (problem) return reply(400, problem);

      const current = await env.STORE.get(file.current);
      const base = request.headers.get("x-sulsul-base-version");
      if (base !== null && base !== (current ? current.etag : "none")) {
        return reply(409, "서버 판이 그 사이 바뀌었습니다");
      }
      const metadata = { httpMetadata: { contentType: file.contentType } };
      if (current) await env.STORE.put(file.previous, await current.arrayBuffer(), metadata);
      const saved = await env.STORE.put(file.current, body, metadata);
      return reply(200, "saved", { "x-sulsul-version": saved.etag });
    }

    return reply(405, "method not allowed");
  },
};

async function authorized(given, env) {
  const [key, secret] = await Promise.all([
    same(given.key ?? "", env.DICT_KEY),
    same(given.secret ?? "", env.DICT_SECRET),
  ]);
  return key && secret;
}

// 맞는 글자 수에 따라 걸리는 시간이 달라지지 않도록, 해시끼리 고정 시간으로 비교한다.
async function same(given, expected) {
  const encoder = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(given)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  return crypto.subtle.timingSafeEqual(a, b);
}

function reply(status, message, headers = {}) {
  return new Response(message + "\n", {
    status,
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", ...headers },
  });
}
