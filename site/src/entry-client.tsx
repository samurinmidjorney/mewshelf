import { StrictMode } from "react";
import { createRoot, hydrateRoot } from "react-dom/client";
import { App } from "./App";
import { langOf } from "./i18n";
import "./styles/index.css";

const root = document.getElementById("root")!, app = <StrictMode><App lang={langOf(location.pathname)} /></StrictMode>;
if (root.firstElementChild) hydrateRoot(root, app); else createRoot(root).render(app);
