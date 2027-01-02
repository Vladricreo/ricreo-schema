-- Venditori candidati salvati per dopo (Product Console, 02/01/2027): escono dalla coda senza
-- entrare in anagrafica e senza essere scartati, per analizzarli più avanti.
-- Solo un'aggiunta: un valore nuovo in un enum di "product". Nessun dato esistente cambia.
-- Lo legge e lo scrive solo Product Console. Da applicare prima del codice che lo usa.
ALTER TYPE "product"."CompetitorSellerCandidateStatus" ADD VALUE IF NOT EXISTS 'SAVED';
