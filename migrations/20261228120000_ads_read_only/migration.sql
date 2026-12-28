-- Sezione Ads (Amazon Ads e Google Ads, 28/12/2026), in sola lettura: collegamento cifrato,
-- account, campagne, risultati giornalieri per campagna, prodotto e ricerca, report richiesti.
-- Solo aggiunte: sette tabelle nuove in "product". Nessun dato esistente cambia.
-- Le legge e le scrive solo Product Console.

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsConnection" (
    "id" TEXT NOT NULL,
    "platform" TEXT NOT NULL,
    "accessToken" TEXT NOT NULL,
    "refreshToken" TEXT NOT NULL,
    "expiresAt" TIMESTAMPTZ(6) NOT NULL,
    "scopes" TEXT NOT NULL DEFAULT '',
    "consentAt" TIMESTAMPTZ(6) NOT NULL,
    "connectedByUserId" INTEGER,
    "lastSyncAt" TIMESTAMPTZ(6),
    "lastSyncError" TEXT,
    "leaseUntil" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AdsConnection_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsAccount" (
    "id" TEXT NOT NULL,
    "platform" TEXT NOT NULL,
    "externalId" TEXT NOT NULL,
    "name" TEXT NOT NULL DEFAULT '',
    "countryCode" TEXT NOT NULL DEFAULT '',
    "currency" VARCHAR(3) NOT NULL DEFAULT 'EUR',
    "timezone" TEXT NOT NULL DEFAULT '',
    "storeKey" TEXT,
    "managerId" TEXT,
    "isActive" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AdsAccount_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsCampaign" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "externalId" TEXT NOT NULL,
    "name" TEXT NOT NULL DEFAULT '',
    "status" TEXT NOT NULL DEFAULT '',
    "kind" TEXT NOT NULL DEFAULT '',
    "dailyBudget" DECIMAL(12,2),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AdsCampaign_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsDaily" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "campaignId" TEXT NOT NULL,
    "day" DATE NOT NULL,
    "impressions" INTEGER NOT NULL DEFAULT 0,
    "clicks" INTEGER NOT NULL DEFAULT 0,
    "cost" DECIMAL(14,4) NOT NULL DEFAULT 0,
    "orders" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "units" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "sales" DECIMAL(14,4) NOT NULL DEFAULT 0,

    CONSTRAINT "AdsDaily_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsProductDaily" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "campaignId" TEXT NOT NULL,
    "itemId" TEXT NOT NULL,
    "asin" TEXT,
    "title" TEXT NOT NULL DEFAULT '',
    "day" DATE NOT NULL,
    "impressions" INTEGER NOT NULL DEFAULT 0,
    "clicks" INTEGER NOT NULL DEFAULT 0,
    "cost" DECIMAL(14,4) NOT NULL DEFAULT 0,
    "orders" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "units" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "sales" DECIMAL(14,4) NOT NULL DEFAULT 0,

    CONSTRAINT "AdsProductDaily_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsSearchTermDaily" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "campaignId" TEXT NOT NULL,
    "term" TEXT NOT NULL,
    "targeting" TEXT NOT NULL DEFAULT '',
    "matchType" TEXT NOT NULL DEFAULT '',
    "day" DATE NOT NULL,
    "impressions" INTEGER NOT NULL DEFAULT 0,
    "clicks" INTEGER NOT NULL DEFAULT 0,
    "cost" DECIMAL(14,4) NOT NULL DEFAULT 0,
    "orders" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "units" DECIMAL(12,2) NOT NULL DEFAULT 0,
    "sales" DECIMAL(14,4) NOT NULL DEFAULT 0,

    CONSTRAINT "AdsSearchTermDaily_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE IF NOT EXISTS "product"."AdsReportJob" (
    "id" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "reportType" TEXT NOT NULL,
    "dateFrom" DATE NOT NULL,
    "dateTo" DATE NOT NULL,
    "externalId" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'REQUESTED',
    "error" TEXT,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "AdsReportJob_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "AdsConnection_platform_key" ON "product"."AdsConnection"("platform");

CREATE UNIQUE INDEX IF NOT EXISTS "AdsAccount_platform_externalId_key" ON "product"."AdsAccount"("platform", "externalId");

CREATE UNIQUE INDEX IF NOT EXISTS "AdsCampaign_accountId_externalId_key" ON "product"."AdsCampaign"("accountId", "externalId");

CREATE INDEX IF NOT EXISTS "AdsDaily_accountId_day_idx" ON "product"."AdsDaily"("accountId", "day");

CREATE UNIQUE INDEX IF NOT EXISTS "AdsDaily_accountId_campaignId_day_key" ON "product"."AdsDaily"("accountId", "campaignId", "day");

CREATE INDEX IF NOT EXISTS "AdsProductDaily_accountId_day_idx" ON "product"."AdsProductDaily"("accountId", "day");

CREATE UNIQUE INDEX IF NOT EXISTS "AdsProductDaily_accountId_campaignId_itemId_day_key" ON "product"."AdsProductDaily"("accountId", "campaignId", "itemId", "day");

CREATE INDEX IF NOT EXISTS "AdsSearchTermDaily_accountId_day_idx" ON "product"."AdsSearchTermDaily"("accountId", "day");

CREATE UNIQUE INDEX IF NOT EXISTS "AdsSearchTermDaily_accountId_campaignId_term_targeting_matc_key" ON "product"."AdsSearchTermDaily"("accountId", "campaignId", "term", "targeting", "matchType", "day");

CREATE INDEX IF NOT EXISTS "AdsReportJob_accountId_reportType_status_idx" ON "product"."AdsReportJob"("accountId", "reportType", "status");

ALTER TABLE "product"."AdsCampaign" DROP CONSTRAINT IF EXISTS "AdsCampaign_accountId_fkey";
ALTER TABLE "product"."AdsCampaign" ADD CONSTRAINT "AdsCampaign_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "product"."AdsDaily" DROP CONSTRAINT IF EXISTS "AdsDaily_accountId_fkey";
ALTER TABLE "product"."AdsDaily" ADD CONSTRAINT "AdsDaily_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "product"."AdsProductDaily" DROP CONSTRAINT IF EXISTS "AdsProductDaily_accountId_fkey";
ALTER TABLE "product"."AdsProductDaily" ADD CONSTRAINT "AdsProductDaily_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "product"."AdsSearchTermDaily" DROP CONSTRAINT IF EXISTS "AdsSearchTermDaily_accountId_fkey";
ALTER TABLE "product"."AdsSearchTermDaily" ADD CONSTRAINT "AdsSearchTermDaily_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "product"."AdsReportJob" DROP CONSTRAINT IF EXISTS "AdsReportJob_accountId_fkey";
ALTER TABLE "product"."AdsReportJob" ADD CONSTRAINT "AdsReportJob_accountId_fkey" FOREIGN KEY ("accountId") REFERENCES "product"."AdsAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Lette solo via Prisma (postgres, proprietario): RLS senza policy chiude l'accesso anon.
ALTER TABLE "product"."AdsConnection" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsAccount" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsCampaign" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsDaily" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsProductDaily" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsSearchTermDaily" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "product"."AdsReportJob" ENABLE ROW LEVEL SECURITY;
