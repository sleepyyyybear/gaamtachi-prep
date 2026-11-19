package classifier

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
)

// Runner manages the execution of the Dual-BERT triage and semantic cleaning pipeline.
type Runner struct {
	PythonPath string
	ScriptPath string
	Logf       func(format string, args ...any)
}

// NewRunner locates the virtualenv Python and the triage script.
func NewRunner() (*Runner, error) {
	candidates := []string{
		".venv/bin/python3",
		"../.venv/bin/python3",
	}

	var pyPath string
	for _, c := range candidates {
		if abs, err := filepath.Abs(c); err == nil {
			if _, err := os.Stat(abs); err == nil {
				pyPath = abs
				break
			}
		}
	}

	if pyPath == "" {
		p, err := exec.LookPath("python3")
		if err != nil {
			return nil, errors.New("python3 not found; please create a venv or install python3")
		}
		pyPath = p
	}

	scriptCandidates := []string{
		"internal/classifier/bert_triage.py",
		"backend-go/internal/classifier/bert_triage.py",
	}

	var scriptPath string
	for _, s := range scriptCandidates {
		if abs, err := filepath.Abs(s); err == nil {
			if _, err := os.Stat(abs); err == nil {
				scriptPath = abs
				break
			}
		}
	}

	if scriptPath == "" {
		return nil, errors.New("internal/classifier/bert_triage.py not found")
	}

	return &Runner{
		PythonPath: pyPath,
		ScriptPath: scriptPath,
	}, nil
}

// Run executes the triage engine on the input directory and writes clean clinical documents to outputDir.
func (r *Runner) Run(ctx context.Context, inputDir, outputDir string, out io.Writer) error {
	inAbs, err := filepath.Abs(inputDir)
	if err != nil {
		return err
	}
	outAbs, err := filepath.Abs(outputDir)
	if err != nil {
		return err
	}

	cmd := exec.CommandContext(ctx, r.PythonPath, r.ScriptPath, inAbs, outAbs)
	cmd.Env = append(os.Environ(), "PYTHONUNBUFFERED=1")

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	cmd.Stderr = os.Stderr

	if err := cmd.Start(); err != nil {
		return fmt.Errorf("starting bert triage: %w", err)
	}

	scanner := bufio.NewScanner(stdout)
	for scanner.Scan() {
		line := scanner.Text()
		if out != nil {
			fmt.Fprintln(out, line)
		}
		if r.Logf != nil {
			r.Logf("%s", line)
		}
	}

	if err := cmd.Wait(); err != nil {
		return fmt.Errorf("bert triage execution failed: %w", err)
	}

	return nil
}
