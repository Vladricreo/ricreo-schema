-- Registrazioni MQTT (01/12/2026): traffico MQTT di una stampante per una finestra a tempo.
-- Solo tabelle ed enum nuovi. Va applicata prima del deploy del client che la legge. Ripetibile.

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                 WHERE n.nspname = 'print-farm' AND t.typname = 'MqttRecordingStatus') THEN
    CREATE TYPE "print-farm"."MqttRecordingStatus" AS ENUM ('RECORDING', 'COMPLETED', 'INTERRUPTED', 'FAILED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                 WHERE n.nspname = 'print-farm' AND t.typname = 'MqttRecordingOrigin') THEN
    CREATE TYPE "print-farm"."MqttRecordingOrigin" AS ENUM ('PRINTER', 'APP', 'OTHER_CLIENT', 'MARKER', 'SYSTEM');
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS "print-farm"."MqttRecordingSession" (
  "id"              UUID                                NOT NULL DEFAULT gen_random_uuid(),
  "printerId"       UUID                                NOT NULL,
  "printerSerial"   TEXT                                NOT NULL,
  "printerName"     TEXT                                NOT NULL,
  "printerModel"    TEXT,
  "firmwareVersion" TEXT,
  "startedAt"       TIMESTAMPTZ(3)                      NOT NULL DEFAULT now(),
  "endsAt"          TIMESTAMPTZ(3)                      NOT NULL,
  "stoppedAt"       TIMESTAMPTZ(3),
  "status"          "print-farm"."MqttRecordingStatus"  NOT NULL DEFAULT 'RECORDING',
  "stopReason"      TEXT,
  "requestTopic"    BOOLEAN,
  "keep"            BOOLEAN                             NOT NULL DEFAULT false,
  "note"            TEXT,
  "createdBy"       TEXT,
  "messageCount"    INTEGER                             NOT NULL DEFAULT 0,
  CONSTRAINT "MqttRecordingSession_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "MqttRecordingSession_printerId_fkey" FOREIGN KEY ("printerId")
    REFERENCES "print-farm"."Printer"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "MqttRecordingSession_status_idx"
  ON "print-farm"."MqttRecordingSession" ("status");
CREATE INDEX IF NOT EXISTS "MqttRecordingSession_startedAt_idx"
  ON "print-farm"."MqttRecordingSession" ("startedAt" DESC);

CREATE TABLE IF NOT EXISTS "print-farm"."MqttRecordingMessage" (
  "id"         BIGSERIAL                           NOT NULL,
  "sessionId"  UUID                                NOT NULL,
  "seq"        INTEGER                             NOT NULL,
  "at"         TIMESTAMPTZ(3)                      NOT NULL,
  "origin"     "print-farm"."MqttRecordingOrigin"  NOT NULL,
  "topic"      TEXT,
  "section"    TEXT,
  "command"    TEXT,
  "sequenceId" TEXT,
  "isResponse" BOOLEAN                             NOT NULL DEFAULT false,
  "payload"    JSONB                               NOT NULL,
  "changes"    JSONB,
  "bytes"      INTEGER                             NOT NULL DEFAULT 0,
  CONSTRAINT "MqttRecordingMessage_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "MqttRecordingMessage_sessionId_fkey" FOREIGN KEY ("sessionId")
    REFERENCES "print-farm"."MqttRecordingSession"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS "MqttRecordingMessage_sessionId_seq_key"
  ON "print-farm"."MqttRecordingMessage" ("sessionId", "seq");

-- Solo il backend (service role) legge e scrive: niente accesso dai client Supabase.
ALTER TABLE "print-farm"."MqttRecordingSession" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."MqttRecordingSession" FROM anon, authenticated;
ALTER TABLE "print-farm"."MqttRecordingMessage" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "print-farm"."MqttRecordingMessage" FROM anon, authenticated;
