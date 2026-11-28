export default function Home() {
  return (
    <main className="solver-shell">
      <iframe
        className="solver-frame"
        src="/solver/index.html"
        title="QOQORO Solve"
        allow="clipboard-read; clipboard-write"
      />
    </main>
  );
}
