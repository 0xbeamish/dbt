#!/usr/bin/env python3
"""
Script to add a new snapshot for ez_<project>_metrics to the ez_metrics.yml file
"""

import os
import re
import sys
from pathlib import Path

def check_snapshot_exists(project_name, snapshots_file):
    """Check if a snapshot already exists for the given project"""
    with open(snapshots_file, 'r') as f:
        content = f.read()
    
    snapshot_pattern = f'name: ez_{project_name}_metrics_snapshot'
    return snapshot_pattern in content

def add_snapshot(project_name, snapshots_file):
    """Add a new snapshot for the given project to the snapshots file"""
    
    new_snapshot = f'''
  - name: ez_{project_name}_metrics_snapshot
    relation: ref('ez_{project_name}_metrics')
    config:
      <<: *common_config
      database: {project_name}'''
    
    # Append the new snapshot to the end of the file
    with open(snapshots_file, 'a') as f:
        f.write(new_snapshot)
    
    return True

def main():
    # Get the project name from user input
    project_name = input("Enter the project name (e.g., ethereum): ").strip()
    
    if not project_name:
        print("Error: Project name cannot be empty")
        sys.exit(1)
    
    # Validate project name (should be lowercase, alphanumeric + underscores)
    if not re.match(r'^[a-z0-9_]+$', project_name):
        print("Error: Project name should be lowercase, alphanumeric characters and underscores only")
        sys.exit(1)
    
    # Check if the ez_<project>_metrics.sql file exists
    projects_dir = Path("models/projects")
    project_file = projects_dir / project_name / "core" / f"ez_{project_name}_metrics.sql"
    
    # Also check in the root of the project directory (like livepeer)
    project_file_alt = projects_dir / project_name / f"ez_{project_name}_metrics.sql"
    
    if not project_file.exists() and not project_file_alt.exists():
        print(f"Error: Could not find ez_{project_name}_metrics.sql file")
        print(f"Checked locations:")
        print(f"  - {project_file}")
        print(f"  - {project_file_alt}")
        sys.exit(1)
    
    # Check if snapshot already exists
    snapshots_file = "snapshots/ez_metrics.yml"
    
    if not os.path.exists(snapshots_file):
        print(f"Error: Snapshots file {snapshots_file} not found")
        sys.exit(1)
    
    if check_snapshot_exists(project_name, snapshots_file):
        print(f"Snapshot for ez_{project_name}_metrics already exists in {snapshots_file}")
        return
    
    # Add the new snapshot
    if add_snapshot(project_name, snapshots_file):
        print(f"Successfully added snapshot for ez_{project_name}_metrics to {snapshots_file}")
    else:
        print("Error: Failed to add snapshot")
        sys.exit(1)

if __name__ == "__main__":
    main() 