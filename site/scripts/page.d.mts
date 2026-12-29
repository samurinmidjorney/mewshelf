export interface PageHead { lang: string; title: string; description: string; url: string; locale: string; image: string; imagealt: string; alternates: [string, string][] }
export function fill(html: string, page: PageHead, app: string): string;
