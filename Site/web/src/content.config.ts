// Release notes, one file per release and language: src/content/changelog/<lang>/<version>.json.
// Items are short HTML (inline <code>, <span lang>), written to the copy rules in Site/design/SPEC.md.
import { defineCollection } from "astro:content";
import { glob } from "astro/loaders";
import { z } from "astro/zod";

const changelog = defineCollection({
  loader: glob({ pattern: "*/*.json", base: "./src/content/changelog" }),
  schema: z.object({
    version: z.string(),
    date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
    // "Needs server protocol N": shown as a note that links to the update steps.
    needs: z.string().optional(),
    groups: z.array(z.object({ kind: z.enum(["new", "changed", "fixed", "server"]), items: z.array(z.string()).min(1) })).min(1),
  }),
});

export const collections = { changelog };
