type Evento = { ingest_date?: string}

export const handler = async (event: Evento) => {
    const ingestDate = event.ingest_date || new Date().toISOString().slice(0, 10);
    console.log(`Ingest date: ${ingestDate}`);
    return { ok:true, ingest_date: ingestDate };
}