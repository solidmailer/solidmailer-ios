"""Loopback-only test servers. No mail is forwarded. Only synthetic data is used."""
import base64
import email.parser
import email.policy
import http.server
import json
import socketserver
import ssl
import sys
import threading
from pathlib import Path

USER = "alex@example.test"
PASSWORD = "local-test-only"
URL = "https://127.0.0.1:18443"
MAIL = "urn:ietf:params:jmap:mail"
SUBMIT = "urn:ietf:params:jmap:submission"
HEADER = (b"From: Sam <sam@example.test>\r\nTo: Alex <alex@example.test>\r\n"
          b"Subject: Local mail\r\nDate: Sat, 20 Jun 2026 10:00:00 +0000\r\n"
          b"Message-ID: <test-1@example.test>\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n")
MESSAGE = HEADER + b"Delivered in the simulator.\r\n"


class JMAP(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "message/rfc822" if isinstance(body,bytes) else "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authorized(self):
        expected = "Basic " + base64.b64encode(f"{USER}:{PASSWORD}".encode()).decode()
        if self.headers.get("Authorization") != expected:
            self.send_error(401)
            return False
        return True

    def do_GET(self):
        if not self.authorized():
            return
        if self.path == "/.well-known/jmap":
            self.reply(dict(primaryAccounts={MAIL:"owner",SUBMIT:"owner"}, apiUrl=URL+"/jmap",
                            downloadUrl=URL+"/blob/{accountId}/{blobId}/{name}", uploadUrl=URL+"/upload/{accountId}"))
        elif self.path == "/blob/owner/raw/message.eml":
            self.reply(MESSAGE)
        elif self.path == "/blob/owner/oversize/message.eml":
            self.send_response(200)
            self.send_header("Content-Type","message/rfc822")
            self.send_header("Content-Length", str(26 * 1024 * 1024))
            self.end_headers()
            # Supply enough bytes for HTTP content detection. A client that
            # ignores Content-Length will stall and get a truncated-body error.
            self.connection.settimeout(5)
            try:
                self.wfile.write(HEADER + b"0" * 65536)
                self.connection.recv(1)
            except OSError:
                pass
        elif self.path == "/blob/owner/unbounded/message.eml":
            self.send_response(200)
            self.send_header("Content-Type","message/rfc822")
            self.end_headers()
            block = b"0" * 65536
            try:
                for _ in range(26 * 16):
                    self.wfile.write(block)
            except OSError:
                pass  # The client closes as soon as the cumulative limit is hit.
        elif self.path == "/blob/owner/redirect/message.eml":
            self.send_response(302)
            self.send_header("Location", URL + "/blob/owner/raw/message.eml")
            self.end_headers()
        else:
            self.send_error(404)

    def do_POST(self):
        if not self.authorized():
            return
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/upload/owner":
            assert body == b"attached"
            self.reply({"accountId":"owner","blobId":"part"})
            return
        name, args, call = json.loads(body)["methodCalls"][0]
        assert self.path == "/jmap" and args["accountId"] == "owner"
        response = dict(accountId="owner")
        if name == "Mailbox/get":
            response["list"] = [dict(id=s,name=s,role=s) for s in ("inbox","sent","drafts","trash")]
        elif name == "Identity/get":
            response["list"] = [dict(id="sender",name="Alex",email=USER)]
        elif name == "Email/query":
            assert args["filter"]["inMailbox"] == "inbox"
            response["ids"] = ["1"]
        elif name == "Email/get":
            response["list"] = [{"id":"1","blobId":"raw","from":[{"email":"sam@example.test"}],
                                 "subject":"Local mail","size":len(MESSAGE),"receivedAt":"2026-06-20T10:00:00Z"}]
        elif name == "Email/set" and "update" in args:
            assert args["update"]["1"] == {"keywords/$seen": True}
            response["updated"] = {"1":None}
        elif name == "Email/set":
            letter = args["create"]["draft"]
            assert letter["to"][0]["email"] == "sam@example.test" and letter["attachments"][0]["blobId"] == "part"
            response["created"] = {"draft":{"id":"out"}}
        elif name == "EmailSubmission/set":
            assert args["create"]["send"] == {"identityId":"sender","emailId":"out"}
            assert args["onSuccessUpdateEmail"]["#send"]["mailboxIds"] == {"sent": True}
            response["created"] = {"send":{"id":"ok"}}
        else:
            self.send_error(400)
            return
        result = [[name, response, call]]
        if name == "EmailSubmission/set":
            result.append(["Email/set",{"accountId":"owner","updated":{"out":None}},call])
        self.reply({"methodResponses":result})


class Service(socketserver.StreamRequestHandler):
    def send(self, line):
        self.wfile.write((line+"\r\n").encode())

    def line(self):
        return self.rfile.readline(65536).decode().rstrip("\r\n")


class POP(Service):
    def handle(self):
        self.send("+OK local")
        while line := self.line():
            cmd = line.split()[0].upper()
            if cmd == "QUIT":
                self.send("+OK")
                return
            if cmd == "STAT":
                self.send(f"+OK 1 {len(MESSAGE)}")
            elif cmd == "CAPA":
                self.send("+OK\r\nUSER\r\nUIDL\r\nTOP\r\n.")
            elif cmd == "LIST":
                self.send(f"+OK\r\n1 {len(MESSAGE)}\r\n.")
            elif cmd == "UIDL":
                self.send("+OK\r\n1 pop-uid\r\n.")
            elif cmd in ("TOP","RETR"):
                self.send("+OK")
                self.wfile.write(HEADER if cmd=="TOP" else MESSAGE)
                self.send(".")
            elif line in ("USER "+USER,"PASS "+PASSWORD,"NOOP"):
                self.send("+OK")
            else:
                self.send("-ERR")


class IMAP(Service):
    def handle(self):
        self.send("* OK Test")
        while line := self.line():
            tag, cmd, *_ = line.split()
            cmd = cmd.upper()
            if cmd == "CAPABILITY":
                self.send("* CAPABILITY IMAP4rev1 MOVE UIDPLUS")
            elif cmd in ("LIST","LSUB"):
                self.send('* LIST (\\HasNoChildren) "/" "INBOX"')
                self.send('* LIST (\\HasNoChildren \\Sent) "/" "Sent"')
            elif cmd == "APPEND":
                assert "Sent" in line
                size = int(line.rsplit("{",1)[1].rstrip("}+"))
                if not line.endswith("+}"):
                    self.send("+ Continue")
                raw = self.rfile.read(size)
                self.rfile.readline()
                assert b"Subject: Example" in raw and b"\r\nBcc:" not in raw
                self.send(tag+" OK [APPENDUID 32 9] Saved")
                continue
            elif cmd in ("SELECT","EXAMINE"):
                self.send("* 1 EXISTS\r\n* 0 RECENT\r\n* FLAGS (\\Seen \\Flagged)\r\n* OK [UIDVALIDITY 32] Stable\r\n* OK [UIDNEXT 8] Next")
                self.send(tag+" OK [READ-WRITE] Selected")
                continue
            elif cmd == "STATUS":
                self.send('* STATUS "INBOX" (MESSAGES 1 UIDNEXT 8 UIDVALIDITY 32 UNSEEN 1)')
            elif "FETCH" in line.upper():
                prefix = "* 1 FETCH (UID 7 FLAGS () "
                if "HEADER" in line.upper() or "ENVELOPE" in line.upper():
                    prefix += f'RFC822.SIZE {len(MESSAGE)} INTERNALDATE "20-Jun-2026 10:00:00 +0000" '
                    prefix += 'BODYSTRUCTURE ("TEXT" "PLAIN" ("CHARSET" "UTF-8") NIL NIL "7BIT" 27 1) '
                    if "ENVELOPE" in line.upper():
                        sender = '(("Sam" NIL "sam" "example.test"))'
                        to = '(("Alex" NIL "alex" "example.test"))'
                        prefix += 'ENVELOPE ("Sat, 20 Jun 2026 10:00:00 +0000" "Local mail" '
                        prefix += f'{sender} {sender} {sender} {to} NIL NIL NIL "<test-1@example.test>") '
                        self.send(prefix+"BODY[HEADER.FIELDS (REFERENCES)] {2}")
                        self.wfile.write(b"\r\n")
                    else:
                        self.send(prefix+f'BODY[HEADER] {{{len(HEADER)}}}')
                        self.wfile.write(HEADER)
                else:
                    self.send(prefix+f"BODY[] {{{len(MESSAGE)}}}")
                    self.wfile.write(MESSAGE)
                self.send(")")
            elif cmd == "LOGOUT":
                self.send("* BYE\r\n"+tag+" OK")
                return
            elif cmd == "LOGIN" and (USER not in line or PASSWORD not in line):
                self.send(tag+" NO Bad credentials")
                continue
            elif cmd not in ("LOGIN","NOOP","CLOSE","UID"):
                self.send(tag+" BAD Unsupported")
                continue
            self.send(tag+" OK Done")


class SMTP(Service):
    def handle(self):
        self.send("220 localhost ESMTP")
        signed_in = False
        recipients = set()
        while line := self.line():
            cmd = line.split()[0].upper()
            if cmd in ("HELO","EHLO"):
                self.send("250-localhost\r\n250-AUTH PLAIN LOGIN\r\n250 SIZE 30000000")
            elif cmd == "AUTH":
                if line.upper().startswith("AUTH PLAIN"):
                    if len(line.split()) == 2:
                        self.send("334 ")
                        auth = self.line()
                    else:
                        auth = line.split()[-1]
                    fields = base64.b64decode(auth).decode().split("\x00")[-2:]
                else:
                    fields = []
                    for challenge in ("VXNlcm5hbWU6","UGFzc3dvcmQ6"):
                        self.send("334 "+challenge)
                        fields.append(base64.b64decode(self.line()).decode())
                signed_in = fields == [USER,PASSWORD]
                self.send("235 Signed in" if signed_in else "535 Bad credentials")
            elif cmd == "QUIT":
                self.send("221 Bye")
                return
            elif not signed_in:
                self.send("530 Sign in")
            elif cmd == "RCPT":
                recipients.add(line.split("<")[1].split(">")[0])
                self.send("250 Recipient ok")
            elif cmd == "DATA":
                self.send("354 Go")
                lines = []
                while True:
                    data = self.rfile.readline(65536)
                    if not data or data == b".\r\n":
                        break
                    lines.append(data)
                message = email.parser.BytesParser(policy=email.policy.default).parsebytes(b"".join(lines))
                valid = (message["Subject"] == "Example" and "Bcc" not in message
                         and recipients == {"sam@example.test","hidden@example.test"}
                         and any(part.get_payload(decode=True) == b"attached" for part in message.iter_attachments()))
                self.send("250 Accepted" if valid else "550 Unexpected")
            else:
                self.send("250 Accepted")


if __name__ == "__main__":
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(sys.argv[1], sys.argv[2])
    for port,handler in [(18443,JMAP),(18993,IMAP),(18995,POP),(18465,SMTP)]:
        server = socketserver.ThreadingTCPServer(("127.0.0.1",port),handler)
        server.socket = ctx.wrap_socket(server.socket,server_side=True)
        threading.Thread(target=server.serve_forever,daemon=True).start()
    Path(sys.argv[3]).touch()
    threading.Event().wait()
