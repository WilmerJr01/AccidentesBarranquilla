import { S3Client, PutObjectCommand } from "@aws-sdk/client-s3";
import type { Accidente } from "./socrata";

const s3Client = new S3Client({ forcePathStyle: true });
const BUCKET_NAME = "accidentes-lake";

export async function guardarAccidentes(fecha: string, pagina: number, contenido: Accidente[]) {
    const cuerpo = contenido.map(accidente => JSON.stringify(accidente)).join("\n") + "\n";
    const key = `bronze/accidentes/ingest_date=${fecha}/pagina-${String(pagina).padStart(4, '0')}.jsonl`;
    const command = new PutObjectCommand({
        Bucket: BUCKET_NAME,
        Key: key,
        Body: cuerpo,
        ContentType: "application/json"
    });
    await s3Client.send(command);
    return key;
}