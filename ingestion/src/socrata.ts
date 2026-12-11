const URL_BASE = "https://www.datos.gov.co/resource/yb9r-2dsi.json";

export type Accidente = Record<string, unknown>;

async function pedirPagina(pagina: number, size: number): Promise<Accidente[]> {
    const params = new URLSearchParams({
        "$order": ":id",
        "$limit": size.toString(),
        "$offset": (pagina * size).toString(),
    });
    const url = `${URL_BASE}?${params.toString()}`;
    const response = await fetch(url);
    if (!response.ok) {
        throw new Error(`Error al obtener la página ${pagina}: ${response.status}`);
    }
    const data = (await response.json()) as Accidente[];
    return data;
}

export async function* obtenerTodasLasPaginas(size: number = 1000){
    let pagina = 0;
    while (true){
        const paginaActual = await pedirPagina(pagina, size);
        if (paginaActual.length === 0) break;
        yield paginaActual;
        if (paginaActual.length < size) break;
        pagina++;
    }
}