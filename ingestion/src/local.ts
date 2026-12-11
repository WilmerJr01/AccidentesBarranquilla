import {obtenerTodasLasPaginas} from "./socrata";
import {guardarAccidentes} from "./s3";

const ESPERADO = 28865

async function main() {
    let totalAccidentes = 0;
    let pagina = 0;
    const fecha = new Date().toISOString().slice(0, 10);

    for await (const accidentes of obtenerTodasLasPaginas()) {
        totalAccidentes += accidentes.length;
        await guardarAccidentes(fecha, pagina, accidentes);
        console.log(`Página ${pagina}: ${accidentes.length} accidentes`);
        pagina++;
    }

    console.log(`Total de accidentes obtenidos: ${totalAccidentes}`);
    console.log(`Accidentes esperados: ${ESPERADO}`);
}

main()