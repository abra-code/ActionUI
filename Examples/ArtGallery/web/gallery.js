// The paintings: the data, and the one request that gets them. Nothing here knows about ActionUI.
//
// They come from the Art Institute of Chicago's public API (https://api.artic.edu/docs), which needs no key and answers
// pages from other web sites, though not from localhost. The same as ../swift/Gallery.swift, which the apps written in
// Swift share.

// Paintings the museum marks as both highlights and in the public domain, and that have a short story. The short story
// and the facts are CC0; the API's longer "description" is not, so it is not requested.
const query = {
  limit: 100,
  fields: ["id", "title", "artist_title", "date_display", "medium_display", "short_description", "image_id",
           "is_public_domain"],
  query: { bool: { must: [
    { term: { is_public_domain: true } },
    { term: { is_boosted: true } },
    { term: { "classification_titles.keyword": "painting" } },
    { exists: { field: "short_description" } },
    { exists: { field: "image_id" } },
  ] } },
};

export async function loadPaintings() {
  const response = await fetch("https://api.artic.edu/api/v1/artworks/search", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(query),
  });
  if (!response.ok) throw new Error(`the museum answered ${response.status}`);
  const { data } = await response.json();
  return data
    .filter((artwork) => artwork.is_public_domain === true && artwork.image_id && artwork.short_description)
    .map((artwork) => ({
      title: artwork.title ?? "Untitled",
      artist: artwork.artist_title ?? "Unknown artist",
      date: artwork.date_display ?? "",
      medium: artwork.medium_display ?? "",
      // Some stories put titles in HTML emphasis, <em>The Bath</em>; the tags are left out.
      story: artwork.short_description.replace(/<\/?[a-z]+>/gi, ""),
      // 843 and 200 pixels wide are sizes the museum's image server keeps ready.
      pictureURL: `https://www.artic.edu/iiif/2/${artwork.image_id}/full/843,/0/default.jpg`,
      thumbnailURL: `https://www.artic.edu/iiif/2/${artwork.image_id}/full/200,/0/default.jpg`,
      pageURL: `https://www.artic.edu/artworks/${artwork.id}`,
    }));
}
