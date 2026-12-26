// Art Gallery - ActionUI example: the app for the web.
//
// The UI is the JSON in ../shared, the same three files the other apps use. This file is what its actions do and what
// its elements show, by id: ../swift/GalleryWindow.swift, which the apps written in Swift share, in JavaScript.
//
// Each screen has a wide and a narrow arrangement and picks one by its own size, so nothing here knows about sizes.
//
// `actionui` and the JSON files beside this one are links, so ../package_web_app.sh can make a folder that stands alone.

import { Application, Window } from "./actionui/src/ActionUI.js";
import { loadPaintings } from "./gallery.js";

// The ids in ../shared.
const ID = {
  stack: 1, painting: 3, spinner: 5, closed: 6,
  subtitle: 10, pictures: 11,
  picture: 20, artist: 21, title: 22, facts: 23, story: 24, strip: 25,
  slideshow: 32, share: 33,
};
const SLIDESHOW_INTERVAL = 8000;

let paintings = [];
let current = 0;
let isLoading = false;
let paintingLoaded = false;
let slideshow = null;

const app = new Application({ name: "Art Gallery" });
const win = await Window.fromURL("./ArtGallery.json");

// An action from a template row has the row's index in viewPartID.
app.action("gallery.load", load);
app.action("wall.loaded", fillWall);
app.action("painting.loaded", () => { paintingLoaded = true; fillPainting(); });
app.action("painting.open", ({ viewPartID }) => open(viewPartID));
app.action("strip.open", ({ viewPartID }) => show(stripStart() + viewPartID));
app.action("painting.previous", () => show(current - 1));
app.action("painting.next", () => show(current + 1));
app.action("painting.slideshow", toggleSlideshow);

app.presentWindow(win, document.getElementById("root"));
load();

async function load() {
  if (paintings.length > 0 || isLoading) return;
  isLoading = true;
  setHidden(ID.closed, true);
  setHidden(ID.spinner, false);
  try {
    paintings = await loadPaintings();
  } catch (error) {
    console.warn("Art Gallery: no paintings:", error);
  }
  isLoading = false;
  setHidden(ID.spinner, true);
  setHidden(ID.closed, paintings.length > 0);
  fillWall();
}

function open(index) {
  if (!paintings[index]) return;
  current = index;
  // The first time, the page is not loaded yet: it is filled when it reports painting.loaded.
  if (paintingLoaded) fillPainting();
  win.setState(ID.stack, "navigationPath", [ID.painting]);
}

// Shows another painting, going around at both ends. By hand, it ends the slideshow.
function show(index, bySlideshow = false) {
  if (paintings.length === 0) return;
  if (!bySlideshow) stopSlideshow();
  current = (index + paintings.length) % paintings.length;
  fillPainting();
}

// The slideshow

function toggleSlideshow() {
  if (slideshow !== null) {
    stopSlideshow();
    return;
  }
  win.setElementProperty(ID.slideshow, "systemImage", "pause.fill");
  slideshow = setInterval(() => {
    // Going back to the wall ends it.
    if (!win.getState(ID.stack, "navigationPath")?.length) stopSlideshow();
    else show(current + 1, true);
  }, SLIDESHOW_INTERVAL);
}

function stopSlideshow() {
  if (slideshow === null) return;
  clearInterval(slideshow);
  slideshow = null;
  win.setElementProperty(ID.slideshow, "systemImage", "play.fill");
}

// Filling the screens

function fillWall() {
  if (paintings.length === 0) return;
  win.setString(ID.subtitle, 0, `${paintings.length} paintings from the Art Institute of Chicago`);
  win.setElementRows(ID.pictures, paintings.map((p) => [p.pictureURL, p.artist, p.title, p.date]));
}

function fillPainting() {
  const painting = paintings[current];
  if (!painting) return;
  win.setString(ID.picture, 0, painting.pictureURL);
  win.setString(ID.artist, 0, painting.artist.toUpperCase());
  win.setString(ID.title, 0, painting.title);
  win.setString(ID.facts, 0, [painting.date, painting.medium].filter(Boolean).join("  -  "));
  win.setString(ID.story, 0, painting.story);
  win.setElementProperty(ID.share, "item", painting.pageURL);
  // Only the wide arrangement shows the strip, but it can be filled at any time.
  const start = stripStart();
  win.setElementRows(ID.strip, paintings.slice(start, start + stripCount()).map((p, index) =>
    [p.thumbnailURL, String(start + index === current)]));
}

// The strip shows the current painting and its neighbors.
function stripCount() {
  return Math.min(9, paintings.length);
}

function stripStart() {
  return Math.min(Math.max(current - Math.floor(stripCount() / 2), 0), paintings.length - stripCount());
}

function setHidden(id, hidden) {
  win.setElementProperty(id, "hidden", hidden);
}
